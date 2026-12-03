// SPDX-License-Identifier: Apache-2.0
use crate::napi::{Env, Handle, check, value};
use core::{
    ffi::c_char,
    ptr::{null, null_mut},
};
use fadews_json::{Atom, Error, Host, Result};

// napi_property_descriptor from node_api_types.h. Define own data
// properties, including "__proto__", without calling inherited setters.
#[repr(C)]
struct Descriptor {
    utf8name: *const c_char,
    name: Handle,
    method: Handle,
    getter: Handle,
    setter: Handle,
    value: Handle,
    attributes: i32,
    data: Handle,
}
unsafe extern "C" {
    fn napi_get_boolean(e: Env, b: bool, out: *mut Handle) -> i32;
    fn napi_create_array(e: Env, out: *mut Handle) -> i32;
    fn napi_create_double(e: Env, n: f64, out: *mut Handle) -> i32;
    fn napi_define_properties(e: Env, obj: Handle, count: usize, props: *const Descriptor) -> i32;
}

struct Js(Env);
impl Host for Js {
    type Value = Handle;
    fn atom(&self, a: Atom<'_>) -> Result<Handle> {
        let env = self.0;
        match a {
            Atom::Null => env.null(),
            Atom::Bool(v) => value(|o| unsafe { napi_get_boolean(env, v, o) }),
            Atom::Int(v) => return self.atom(Atom::Float(v as f64)),
            Atom::Uint(v) => env.number(v),
            Atom::Float(v) => value(|o| unsafe { napi_create_double(env, v, o) }),
            Atom::Str(s) => env.string(s.as_bytes()),
            Atom::Object => env.object(),
            Atom::Array => value(|o| unsafe { napi_create_array(env, o) }),
        }
        .map_err(|_| Error)
    }
    fn typed_uint(&self, n: u64) -> Result<Handle> {
        if n > 9_007_199_254_740_991 {
            return Err(Error);
        }
        self.atom(Atom::Uint(n))
    }
    fn put(&self, obj: &Handle, name: Handle, value: Handle) -> Result<()> {
        let d = Descriptor {
            utf8name: null(),
            name,
            method: null_mut(),
            getter: null_mut(),
            setter: null_mut(),
            value,
            attributes: 7,
            data: null_mut(),
        };
        check(unsafe { napi_define_properties(self.0, *obj, 1, &d) }).map_err(|_| Error)
    }
    fn push(&self, obj: &Handle, mut idx: u32, child: Handle) -> Result<()> {
        let mut key = [0; 10];
        let mut p = 10;
        loop {
            p -= 1;
            key[p] = b'0' + (idx % 10) as u8;
            idx /= 10;
            if idx == 0 {
                break;
            }
        }
        let name = self.0.string(&key[p..]).map_err(|_| Error)?;
        self.put(obj, name, child)
    }
}

fn decode(env: Env, info: Handle, typed: bool) -> crate::napi::Result<Handle> {
    let a = env.args(info, if typed { 2 } else { 1 })?;
    let h = Js(env);
    let parsed = if typed {
        env.with_binary(a[0], |payload| {
            env.with_binary(a[1], |context| fadews_json::event(&h, payload, context))
        })??
    } else {
        env.with_binary(a[0], |b| h.payload(b))?
    };
    parsed.or_else(|_| env.invalid(c"Invalid JSON or event context"))
}
unsafe extern "C" fn parse_json(e: Env, info: Handle) -> Handle {
    e.finish(decode(e, info, false))
}
unsafe extern "C" fn parse_event(e: Env, info: Handle) -> Handle {
    e.finish(decode(e, info, true))
}
pub fn register(e: Env, exports: Handle) -> crate::napi::Result<()> {
    e.register(exports, c"parseJson", parse_json)?;
    e.register(exports, c"parseEvent", parse_event)
}

pub fn parse_body(env: Env, bytes: &[u8]) -> Result<Handle> {
    Js(env).payload(bytes)
}
