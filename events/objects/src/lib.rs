// SPDX-License-Identifier: Apache-2.0
//! Optional typed payload bridge. Only the pinned AWS decoder reads JSON.
use aws_lambda_events::{encodings::Base64Data, event::sqs::*};
use std::collections::HashMap;
use std::ptr;

// The counting pass skips string and binary contents. Reserve exactly once,
// even for a sparse record whose defaults expand beyond the input size.
trait Sink {
    fn append_bytes(&mut self, field: &[u8]);
}
impl Sink for usize {
    fn append_bytes(&mut self, field: &[u8]) {
        *self = self.checked_add(field.len()).expect("length overflow");
    }
}
impl Sink for Vec<u8> {
    fn append_bytes(&mut self, field: &[u8]) {
        self.extend_from_slice(field);
    }
}

trait Project {
    fn write(&self, out: &mut impl Sink);
}

fn count(n: usize, out: &mut impl Sink) {
    out.append_bytes(&u32::try_from(n).expect("length overflow").to_le_bytes());
}
impl Project for String {
    fn write(&self, out: &mut impl Sink) {
        count(self.len(), out);
        out.append_bytes(self.as_bytes());
    }
}
impl Project for Base64Data {
    fn write(&self, out: &mut impl Sink) {
        count(self.len(), out);
        out.append_bytes(&self.0);
    }
}
impl<T: Project> Project for Option<T> {
    fn write(&self, out: &mut impl Sink) {
        count(self.is_some() as usize, out);
        if let Some(item) = self {
            item.write(out);
        }
    }
}
impl<T: Project> Project for Vec<T> {
    fn write(&self, out: &mut impl Sink) {
        count(self.len(), out);
        for item in self {
            item.write(out);
        }
    }
}
impl<T: Project> Project for HashMap<String, T> {
    fn write(&self, out: &mut impl Sink) {
        count(self.len(), out);
        for (k, v) in self {
            k.write(out);
            v.write(out);
        }
    }
}

macro_rules! records {
    ($symbol:literal, $($id:literal => $name:ident { $($f:ident: $t:ty),* }),* $(,)?) => {
        $(impl Project for $name {
            fn write(&self, out: &mut impl Sink) {
                $(<$t as Project>::write(&self.$f, out);)*
            }
        })*
        /// # Safety
        /// payload must be live and immutable during this call. size must point to a
        /// writable size_t outside the input. On success free the result exactly once.
        #[unsafe(export_name = $symbol)]
        pub unsafe extern "C" fn ric_objects_parse(
            id: u32, payload: *const u8, len: usize, size: *mut usize
        ) -> *mut u8 {
            unsafe { project(id, payload, len, size) }
        }
        fn parse(id: u32, payload: &[u8]) -> Option<Vec<u8>> {
            match id {
                $($id => {
                    let model = serde_json::from_slice::<$name>(payload).ok()?;
                    let mut size = 0usize;
                    model.write(&mut size);
                    let mut out = Vec::with_capacity(size);
                    model.write(&mut out);
                    Some(out)
                })*
                _ => None
            }
        }
    };
}

include!("records.rs");

unsafe fn project(id: u32, payload: *const u8, len: usize, size: *mut usize) -> *mut u8 {
    if size.is_null() {
        return ptr::null_mut();
    }
    unsafe { *size = 0 };
    if payload.is_null() || len == 0 || len > isize::MAX as usize {
        return ptr::null_mut();
    }
    let bytes = unsafe { std::slice::from_raw_parts(payload, len) };
    match std::panic::catch_unwind(|| parse(id, bytes)) {
        Ok(Some(out)) => {
            unsafe { *size = out.len() };
            Box::into_raw(out.into_boxed_slice()).cast()
        }
        _ => ptr::null_mut(),
    }
}

/// # Safety
/// data and size must be the unchanged result pair from ric_objects_parse.
/// No references to the buffer may remain after this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ric_objects_free(data: *mut u8, size: usize) {
    if !data.is_null() {
        drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(data, size)) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_bad_calls() {
        let mut size = 999;
        unsafe {
            assert!(ric_objects_parse(1, ptr::null(), 5, &mut size).is_null());
            assert_eq!(size, 0);
            assert!(ric_objects_parse(1, b"{}".as_ptr(), 2, ptr::null_mut()).is_null());
            assert!(ric_objects_parse(99, b"{}".as_ptr(), 2, &mut size).is_null());
            assert_eq!(size, 0);
        }
    }
}
