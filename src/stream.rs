// SPDX-License-Identifier: Apache-2.0
use crate::{Error, Result, accept, digits, header, http, socket::Socket};
use alloc::vec::Vec;
use base64::{Engine, engine::general_purpose::STANDARD};

/// Writes are incremental and block under backpressure. Dropping an
/// unfinished stream closes the socket without claiming success.
pub struct Stream(Option<Socket>);

impl Stream {
    pub(crate) fn new(s: Socket) -> Self {
        Self(Some(s))
    }

    pub fn write(&mut self, data: &[u8]) -> Result<()> {
        let s = self.0.as_ref().ok_or(Error::InvalidState)?;
        // A zero-size HTTP chunk terminates the stream. Ignore empty writes.
        if data.is_empty() {
            return Ok(());
        }
        if s.send_parts([digits(data.len(), 16, &mut [0; 20]), b"\r\n", data, b"\r\n"])
            .is_none()
        {
            self.0 = None;
            return Err(Error::Transport);
        }
        Ok(())
    }

    /// Close the connection after the Runtime API acknowledges the last
    /// chunk. On a handler failure, pass (error type, raw JSON error body).
    /// The transport base64-encodes the error body for the HTTP trailer.
    pub fn finish(mut self, error: Option<(&[u8], &[u8])>) -> Result<()> {
        let s = self.0.take().ok_or(Error::InvalidState)?;
        let mut tail = Vec::from(b"0\r\n".as_slice());
        if let Some((kind, body)) = error {
            if kind.is_empty() || body.is_empty() {
                return Err(Error::InvalidInput);
            }
            header(&mut tail, b"Lambda-Runtime-Function-Error-Type: ", kind)?;
            header(
                &mut tail,
                b"Lambda-Runtime-Function-Error-Body: ",
                STANDARD.encode(body).as_bytes(),
            )?;
        }
        tail.extend_from_slice(b"\r\n");
        s.send(&tail).ok_or(Error::Transport)?;
        let r = http::receive(&s, &mut tail, http::Mode::Ack).ok_or(Error::Transport)?;
        accept(&r)
    }
}
