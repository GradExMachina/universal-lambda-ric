// SPDX-License-Identifier: Apache-2.0
//! Blocking Lambda Runtime API transport. Callers own scheduling,
//! serialization and the lifetime of each reusable event buffer.
#![no_std]
extern crate alloc;

mod http;
mod socket;
mod stream;
pub use stream::Stream;

use alloc::{sync::Arc, vec::Vec};
use core::{ffi::CStr, mem::MaybeUninit};
use http::{Mode, Response};
use socket::{Endpoint, Socket};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Transport,
    InvalidInput,
    MissingRequestId,
    InvalidState,
    Http(u16),
}

impl Error {
    /// Stable status codes for bindings. Zero is reserved for success.
    pub fn code(self) -> i32 {
        match self {
            Self::Transport => -1,
            Self::InvalidInput => -2,
            Self::MissingRequestId => -3,
            Self::InvalidState => -4,
            Self::Http(code) => i32::from(code),
        }
    }
}

type Result<T> = core::result::Result<T, Error>;

#[repr(usize)]
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Field {
    Deadline,
    RequestId,
    Trace,
    Arn,
    Context,
    Identity,
    Tenant,
    ContentType,
    InvocationId,
}

impl Field {
    pub const ALL: [Self; 9] = [
        Self::Deadline,
        Self::RequestId,
        Self::Trace,
        Self::Arn,
        Self::Context,
        Self::Identity,
        Self::Tenant,
        Self::ContentType,
        Self::InvocationId,
    ];
    pub fn key(self) -> &'static CStr {
        http::KEYS[self as usize]
    }
}

/// Holds one event. Views remain valid until this object is reused.
#[derive(Default)]
pub struct Event {
    bytes: Vec<u8>,
    response: Response,
}

impl Event {
    pub fn header(&self, field: Field) -> &[u8] {
        &self.bytes[self.response.fields[field as usize]
            .clone()
            .unwrap_or_default()]
    }

    pub fn deadline_ms(&self) -> u64 {
        core::str::from_utf8(self.header(Field::Deadline))
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or_default()
    }

    /// The entire event after poll(), or the buffered prefix after poll_prefix().
    pub fn body(&self) -> &[u8] {
        &self.bytes[self.response.body..]
    }

    pub fn reply(&self) -> Reply<'_> {
        Reply {
            request_id: self.header(Field::RequestId),
            invocation_id: self.header(Field::InvocationId),
            content_type: b"application/json",
        }
    }

    /// Invalidate all metadata and lend the empty allocation back to the
    /// caller, e.g. to encode a V8 string before posting it.
    pub fn scratch(&mut self) -> &mut Vec<u8> {
        self.response = Response::default();
        self.bytes.clear();
        &mut self.bytes
    }

    pub fn recycle(&mut self, max_capacity: usize) {
        if self.scratch().capacity() > max_capacity {
            self.bytes = Vec::new();
        }
    }
}

#[derive(Clone, Copy)]
pub struct Reply<'a> {
    /// Already URI-encoded, as supplied by the Node RIC.
    pub request_id: &'a [u8],
    pub invocation_id: &'a [u8],
    pub content_type: &'a [u8],
}

#[derive(Clone, Copy)]
pub enum Phase {
    Init,
    Restore,
}

struct Pending {
    socket: Socket,
    remaining: usize,
    reusable: bool,
}

/// One serial connection. For concurrent long polls, use independent
/// clients created by connection(). No lock is held across an exchange.
pub struct Client {
    endpoint: Arc<Endpoint>,
    idle: Option<Socket>,
    pending: Option<Pending>,
    head: Vec<u8>,
    pid: libc::pid_t,
}

fn valid(value: &[u8]) -> bool {
    !value.iter().any(|b| b.is_ascii_control() && *b != b'\t')
}

fn header(head: &mut Vec<u8>, name: &[u8], value: &[u8]) -> Result<()> {
    if !valid(value) {
        return Err(Error::InvalidInput);
    }
    if !value.is_empty() {
        head.extend_from_slice(name);
        head.extend_from_slice(value);
        head.extend_from_slice(b"\r\n");
    }
    Ok(())
}

fn digits(mut n: usize, base: usize, buf: &mut [u8; 20]) -> &[u8] {
    let mut pos = buf.len();
    loop {
        pos -= 1;
        buf[pos] = b"0123456789abcdef"[n % base];
        n /= base;
        if n == 0 {
            return &buf[pos..];
        }
    }
}

fn accept(r: &Response) -> Result<()> {
    if (200..300).contains(&r.code) {
        Ok(())
    } else {
        Err(Error::Http(r.code))
    }
}

impl Client {
    pub fn new(authority: &str, user_agent: &str) -> Result<Self> {
        if !valid(user_agent.as_bytes()) {
            return Err(Error::InvalidInput);
        }
        let ep = Endpoint::parse(authority, user_agent.as_bytes()).ok_or(Error::InvalidInput)?;
        Ok(Self::with_endpoint(Arc::new(ep)))
    }

    fn with_endpoint(endpoint: Arc<Endpoint>) -> Self {
        Self {
            endpoint,
            idle: None,
            pending: None,
            head: Vec::new(),
            pid: unsafe { libc::getpid() },
        }
    }

    /// Share configuration but never a socket.
    pub fn connection(&self) -> Self {
        Self::with_endpoint(self.endpoint.clone())
    }
    pub fn same_pool(&self, other: &Self) -> bool {
        Arc::ptr_eq(&self.endpoint, &other.endpoint)
    }

    fn connect(&mut self) -> Result<Socket> {
        // Never return a partially consumed or inherited socket to service.
        self.pending = None;
        let pid = unsafe { libc::getpid() };
        if self.pid != pid {
            self.idle = None;
            self.pid = pid;
        }
        self.idle
            .take()
            .filter(Socket::idle)
            .or_else(|| self.endpoint.connect())
            .ok_or(Error::Transport)
    }

    pub fn poll(&mut self, event: &mut Event) -> Result<()> {
        self.receive(event, Mode::Buffered).map(|_| ())
    }

    /// Returns the number of bytes still unread. If nonzero, call read_tail
    /// with exactly that much space. Starting another exchange drops the
    /// pending socket without replaying the request.
    pub fn poll_prefix(&mut self, event: &mut Event) -> Result<usize> {
        self.receive(event, Mode::Prefix)
    }

    fn receive(&mut self, event: &mut Event, mode: Mode) -> Result<usize> {
        event.scratch();
        let s = self.connect()?;
        s.send(&self.endpoint.next).ok_or(Error::Transport)?;
        let r = http::receive(&s, &mut event.bytes, mode).ok_or(Error::Transport)?;
        accept(&r)?;
        if r.fields[Field::RequestId as usize].is_none() {
            return Err(Error::MissingRequestId);
        }
        let remaining = r.remaining;
        if remaining != 0 {
            self.pending = Some(Pending {
                socket: s,
                remaining,
                reusable: r.reusable,
            });
        } else if r.reusable {
            self.idle = Some(s);
        }
        event.response = r;
        Ok(remaining)
    }

    /// On success every byte of dst is initialized. On failure discard it.
    pub fn read_tail(&mut self, dst: &mut [MaybeUninit<u8>]) -> Result<()> {
        let p = self.pending.take().ok_or(Error::InvalidState)?;
        if p.remaining != dst.len() || self.pid != unsafe { libc::getpid() } {
            return Err(Error::InvalidState);
        }
        p.socket.read_exact(dst).ok_or(Error::Transport)?;
        if p.reusable {
            self.idle = Some(p.socket);
        }
        Ok(())
    }

    fn begin(&mut self, reply: Reply<'_>, error: bool) -> Result<()> {
        let id = reply.request_id;
        if id.is_empty()
            || !id
                .iter()
                .all(|b| b.is_ascii_alphanumeric() || b"-_.!~*'()%".contains(b))
        {
            return Err(Error::InvalidInput);
        }
        let head = &mut self.head;
        head.clear();
        head.extend_from_slice(b"POST /2018-06-01/runtime/invocation/");
        head.extend_from_slice(id);
        head.extend_from_slice(if error { b"/error" } else { b"/response" });
        head.extend_from_slice(&self.endpoint.common);
        header(
            head,
            b"Content-Type: ",
            if reply.content_type.is_empty() {
                b"text/html"
            } else {
                reply.content_type
            },
        )?;
        header(head, b"Lambda-Runtime-Invocation-Id: ", reply.invocation_id)
    }

    fn ack(&mut self, s: Socket) -> Result<()> {
        let r = http::receive(&s, &mut self.head, Mode::Ack);
        if self.head.capacity() > 128 * 1024 {
            self.head = Vec::new();
        }
        let r = r.ok_or(Error::Transport)?;
        accept(&r)?;
        if r.reusable {
            self.idle = Some(s);
        }
        Ok(())
    }

    fn post(&mut self, body: &[u8]) -> Result<()> {
        self.head.extend_from_slice(b"Content-Length: ");
        self.head
            .extend_from_slice(digits(body.len(), 10, &mut [0; 20]));
        self.head.extend_from_slice(b"\r\n\r\n");
        let s = self.connect()?;
        s.send_parts([&self.head, body]).ok_or(Error::Transport)?;
        self.ack(s)
    }

    pub fn respond(&mut self, reply: Reply<'_>, body: &[u8]) -> Result<()> {
        self.begin(reply, false)?;
        self.post(body)
    }

    pub fn invocation_error(
        &mut self,
        reply: Reply<'_>,
        body: &[u8],
        kind: &[u8],
        xray: &[u8],
    ) -> Result<()> {
        self.begin(reply, true)?;
        header(
            &mut self.head,
            b"Lambda-Runtime-Function-Error-Type: ",
            kind,
        )?;
        header(
            &mut self.head,
            b"Lambda-Runtime-Function-XRay-Error-Cause: ",
            xray,
        )?;
        self.post(body)
    }

    pub fn lifecycle_error(&mut self, phase: Phase, kind: &[u8], body: &[u8]) -> Result<()> {
        self.head.clear();
        self.head.extend_from_slice(match phase {
            Phase::Init => b"POST /2018-06-01/runtime/init/error",
            Phase::Restore => b"POST /2018-06-01/runtime/restore/error",
        });
        self.head.extend_from_slice(&self.endpoint.common);
        header(&mut self.head, b"Content-Type: ", b"application/json")?;
        header(
            &mut self.head,
            b"Lambda-Runtime-Function-Error-Type: ",
            kind,
        )?;
        self.post(body)
    }

    /// Custom bootstraps must call this once after initialization with
    /// AWS_LAMBDA_INITIALIZATION_TYPE, then propagate errors and exit.
    pub fn snapstart(
        &mut self,
        initialization: &str,
        before: impl FnOnce() -> Result<()>,
        after: impl FnOnce([u8; 32]) -> Result<()>,
    ) -> Result<()> {
        if initialization != "snap-start" {
            return Ok(());
        }
        if let Err(e) = before() {
            self.lifecycle_error(
                Phase::Init,
                b"Runtime.BeforeSnapshotError",
                br#"{"errorMessage":"Before snapshot failed"}"#,
            )?;
            return Err(e);
        }
        self.restore_next()?;
        let mut seed = [0u8; 32];
        let n = unsafe { libc::getrandom(seed.as_mut_ptr().cast(), seed.len(), 0) };
        let result = if n == 32 {
            after(seed)
        } else {
            Err(Error::Transport)
        };
        if result.is_err() {
            self.lifecycle_error(
                Phase::Restore,
                b"Runtime.AfterRestoreError",
                br#"{"errorMessage":"After restore failed"}"#,
            )?;
        }
        result
    }

    pub fn restore_next(&mut self) -> Result<()> {
        let s = self.connect()?;
        s.send_parts([
            b"GET /2018-06-01/runtime/restore/next",
            &self.endpoint.common,
            b"\r\n",
        ])
        .ok_or(Error::Transport)?;
        // Only HTTP 200 means restore succeeded. Discard this socket
        // rather than carrying it into the first invocation.
        let r = http::receive(&s, &mut self.head, Mode::Ack).ok_or(Error::Transport)?;
        if r.code != 200 {
            return Err(Error::Http(r.code));
        }
        Ok(())
    }

    /// Start a chunked response on a socket owned exclusively by the stream.
    pub fn stream(&mut self, reply: Reply<'_>) -> Result<Stream> {
        self.begin(reply, false)?;
        self.head.extend_from_slice(b"Lambda-Runtime-Function-Response-Mode: streaming\r\nTransfer-Encoding: chunked\r\nTrailer: Lambda-Runtime-Function-Error-Type, Lambda-Runtime-Function-Error-Body\r\nConnection: close\r\n\r\n");
        let s = self.connect()?;
        s.send(&self.head).ok_or(Error::Transport)?;
        Ok(Stream::new(s))
    }
}
