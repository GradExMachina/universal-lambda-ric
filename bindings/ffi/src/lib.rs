// SPDX-License-Identifier: Apache-2.0
//! Ownership, lengths and synchronization requirements are in fadews_ric.h.
#![no_std]
extern crate alloc;

#[path = "../../allocator.rs"]
mod allocator;

use alloc::boxed::Box;
use core::{
    ffi::{CStr, c_char},
    mem::MaybeUninit,
    ptr::null_mut,
    slice,
};
use fadews_lambda_ric_core::{Client, Error, Event, Field, Phase, Reply, Stream};

struct Pool {
    template: Client,
    idle: Option<Box<Session>>,
}
struct Session {
    client: Client,
    event: Event,
}
#[repr(C)]
struct Span {
    data: *const u8,
    len: usize,
}
impl From<&[u8]> for Span {
    fn from(v: &[u8]) -> Self {
        Self {
            data: v.as_ptr(),
            len: v.len(),
        }
    }
}
#[repr(C)]
struct Invocation {
    fields: [Span; Field::ALL.len()],
    prefix: Span,
    remaining: usize,
    deadline: u64,
}

fn status(result: Result<(), Error>) -> i32 {
    result.err().map_or(0, Error::code)
}

// Inputs are borrowed only for the duration of a call. Permit a null
// pointer for optional strings and empty byte regions.
unsafe fn string<'a>(p: *const c_char) -> &'a [u8] {
    if p.is_null() {
        &[]
    } else {
        unsafe { CStr::from_ptr(p).to_bytes() }
    }
}
unsafe fn region<'a>(p: *const u8, n: usize) -> &'a [u8] {
    if n == 0 {
        &[]
    } else {
        unsafe { slice::from_raw_parts(p, n) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ric_init(authority: *const c_char, agent: *const c_char) -> *mut Pool {
    let (Ok(host), Ok(ua)) = (
        core::str::from_utf8(unsafe { string(authority) }),
        core::str::from_utf8(unsafe { string(agent) }),
    ) else {
        return null_mut();
    };
    match Client::new(host, ua) {
        Ok(template) => Box::into_raw(Box::new(Pool {
            template,
            idle: None,
        })),
        Err(_) => null_mut(),
    }
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_free(p: *mut Pool) {
    if !p.is_null() {
        drop(unsafe { Box::from_raw(p) });
    }
}
#[unsafe(no_mangle)]
extern "C" fn ric_acquire(pool: &mut Pool) -> *mut Session {
    Box::into_raw(pool.idle.take().unwrap_or_else(|| {
        Box::new(Session {
            client: pool.template.connection(),
            event: Event::default(),
        })
    }))
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_release(pool: Option<&mut Pool>, s: *mut Session, keep: bool) {
    let mut session = unsafe { Box::from_raw(s) };
    if let Some(p) = pool.filter(|p| keep && session.client.same_pool(&p.template)) {
        session.event.recycle(128 * 1024);
        p.idle = Some(session);
    }
}

#[unsafe(no_mangle)]
extern "C" fn ric_next(s: &mut Session, out: &mut MaybeUninit<Invocation>, split: bool) -> i32 {
    let result = if split {
        s.client.poll_prefix(&mut s.event)
    } else {
        s.client.poll(&mut s.event).map(|_| 0)
    };
    status(result.map(|remaining| {
        out.write(Invocation {
            fields: Field::ALL.map(|f| s.event.header(f).into()),
            prefix: s.event.body().into(),
            remaining,
            deadline: s.event.deadline_ms(),
        });
    }))
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_tail(s: &mut Session, dst: *mut MaybeUninit<u8>, len: usize) -> i32 {
    if len == 0 || dst.is_null() {
        return Error::InvalidInput.code();
    }
    status(
        s.client
            .read_tail(unsafe { slice::from_raw_parts_mut(dst, len) }),
    )
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_post(
    s: &mut Session,
    id: *const c_char,
    body: *const u8,
    len: usize,
    kind: *const c_char,
    inv: *const c_char,
    xray: *const c_char,
    error_type: *const c_char,
) -> i32 {
    unsafe {
        let reply = Reply {
            request_id: string(id),
            content_type: string(kind),
            invocation_id: string(inv),
        };
        let bytes = region(body, len);
        status(if xray.is_null() {
            s.client.respond(reply, bytes)
        } else {
            s.client
                .invocation_error(reply, bytes, string(error_type), string(xray))
        })
    }
}
#[unsafe(no_mangle)]
extern "C" fn ric_restore_next(s: &mut Session) -> i32 {
    status(s.client.restore_next())
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_lifecycle_error(
    s: &mut Session,
    restore: bool,
    kind: *const c_char,
    body: *const u8,
    n: usize,
) -> i32 {
    let phase = if restore { Phase::Restore } else { Phase::Init };
    status(
        s.client
            .lifecycle_error(phase, unsafe { string(kind) }, unsafe { region(body, n) }),
    )
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_stream_open(
    s: &mut Session,
    id: *const c_char,
    kind: *const c_char,
    inv: *const c_char,
    out: &mut MaybeUninit<*mut Stream>,
) -> i32 {
    let reply = unsafe {
        Reply {
            request_id: string(id),
            invocation_id: string(inv),
            content_type: string(kind),
        }
    };
    status(s.client.stream(reply).map(|stream| {
        out.write(Box::into_raw(Box::new(stream)));
    }))
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_stream_write(s: &mut Stream, data: *const u8, len: usize) -> i32 {
    status(s.write(unsafe { region(data, len) }))
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_stream_finish(
    s: *mut Stream,
    kind: *const c_char,
    body: *const u8,
    len: usize,
) -> i32 {
    let stream = unsafe { Box::from_raw(s) };
    let error = (!kind.is_null()).then(|| unsafe { (string(kind), region(body, len)) });
    status(stream.finish(error))
}
#[unsafe(no_mangle)]
unsafe extern "C" fn ric_stream_abort(s: *mut Stream) {
    drop(unsafe { Box::from_raw(s) });
}

// Scalar accessors for FFI hosts that cannot share a repr(C) struct layout.
#[unsafe(no_mangle)]
extern "C" fn ric_poll(s: &mut Session) -> i32 {
    status(s.client.poll(&mut s.event))
}

#[unsafe(no_mangle)]
extern "C" fn ric_view(s: &Session, index: i32, len: &mut usize) -> *const u8 {
    let v = if index == -1 {
        s.event.body()
    } else if let Some(f) = Field::ALL.get(index as usize) {
        s.event.header(*f)
    } else {
        *len = 0;
        return core::ptr::null();
    };
    *len = v.len();
    v.as_ptr()
}

#[cfg(feature = "json")]
mod python_json;
