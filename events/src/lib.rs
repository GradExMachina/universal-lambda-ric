// SPDX-License-Identifier: Apache-2.0
//! Optional AWS service payloads. The shared transport does not link this crate.
pub use aws_lambda_events as aws;
pub use aws_lambda_events::event::*;
pub use fadews_json::{Context, LambdaEvent};
use serde::de::DeserializeOwned;

/// Opt-in payload-only constructor for upstream records and application types.
pub trait Parse: DeserializeOwned {
    fn parse(payload: &[u8]) -> serde_json::Result<Self> {
        serde_json::from_slice(payload)
    }
}
impl<T: DeserializeOwned> Parse for T {}

/// Parse directly into the selected upstream record and the shared context.
/// The Runtime API supplies the payload and context separately.
pub fn decode<T: DeserializeOwned>(
    payload: &[u8],
    context: Context,
) -> serde_json::Result<LambdaEvent<T>> {
    Ok(LambdaEvent {
        payload: T::parse(payload)?,
        context,
    })
}

/// Local envelope for the durable simulator. Operation details stay open.
pub mod durable;

type Check = fn(&[u8]) -> serde_json::Result<()>;

fn check<T: DeserializeOwned>(bytes: &[u8]) -> serde_json::Result<()> {
    serde_json::from_slice::<T>(bytes).map(drop)
}

include!(concat!(env!("OUT_DIR"), "/checks.rs"));

/// Exact upstream path under aws_lambda_events::event, or durable::Invocation.
/// Does not autodetect event types. Some families have overlapping shapes.
pub fn validator(model: &str) -> Option<Check> {
    let i = CHECKS
        .binary_search_by_key(&model, |(name, _)| *name)
        .ok()?;
    Some(CHECKS[i].1)
}

pub fn models() -> impl ExactSizeIterator<Item = &'static str> {
    CHECKS.iter().map(|(name, _)| *name)
}

/// Return 0 for successful decode, 1 for unknown model, 2 for invalid payload,
/// 3 for invalid arguments and 4 for a panic during decoding. No error strings
/// cross the ABI because a serde diagnostic may contain data from the event.
///
/// # Safety
/// Both inputs must be valid, immutable byte ranges for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ric_event_check(
    model: *const u8,
    name_len: usize,
    payload: *const u8,
    size: usize,
) -> i32 {
    if model.is_null()
        || name_len > isize::MAX as usize
        || size > isize::MAX as usize
        || (payload.is_null() && size != 0)
    {
        return 3;
    }
    let Ok(name) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(model, name_len) })
    else {
        return 3;
    };
    let Some(test) = validator(name) else {
        return 1;
    };
    if size == 0 {
        return 2;
    }
    let bytes = unsafe { std::slice::from_raw_parts(payload, size) };
    match std::panic::catch_unwind(|| test(bytes)) {
        Ok(Ok(())) => 0,
        Ok(Err(_)) => 2,
        Err(_) => 4,
    }
}
