// SPDX-License-Identifier: Apache-2.0
//! Called only in the optional CPython extension, with its GIL held.
//! Every Py owns one reference. Insertions retain a reference in the parent.
use core::{
    cell::Cell,
    ffi::{c_long, c_void},
    mem,
    ptr::null_mut,
};
use fadews_json::{Atom, Error, Host, Result};
type Ptr = *mut c_void;
unsafe extern "C" {
    fn Py_DecRef(p: Ptr);
    fn PyBool_FromLong(v: c_long) -> Ptr;
    fn PyLong_FromLongLong(v: i64) -> Ptr;
    fn PyLong_FromUnsignedLongLong(v: u64) -> Ptr;
    fn PyFloat_FromDouble(v: f64) -> Ptr;
    fn PyUnicode_FromStringAndSize(s: *const u8, n: isize) -> Ptr;
    fn PyDict_New() -> Ptr;
    fn PyList_New(n: isize) -> Ptr;
    fn PyDict_SetItem(d: Ptr, k: Ptr, v: Ptr) -> i32;
    fn PyList_Append(l: Ptr, v: Ptr) -> i32;
    fn fadews_none() -> Ptr;
    fn fadews_python_loads(bytes: *const u8, n: isize) -> Ptr;
}
struct Py(Ptr);
impl Py {
    fn new(p: Ptr) -> Result<Self> {
        if p.is_null() { Err(Error) } else { Ok(Self(p)) }
    }
}
impl Drop for Py {
    fn drop(&mut self) {
        unsafe { Py_DecRef(self.0) }
    }
}
struct Python {
    ambiguous: Cell<bool>,
}
impl Host for Python {
    type Value = Py;
    fn atom(&self, a: Atom<'_>) -> Result<Py> {
        Py::new(unsafe {
            match a {
                Atom::Null => fadews_none(),
                Atom::Bool(b) => PyBool_FromLong(b.into()),
                Atom::Int(n) => PyLong_FromLongLong(n),
                Atom::Uint(n) => PyLong_FromUnsignedLongLong(n),
                Atom::Float(f) => {
                    // Serde may represent an overflowing integer or literal -0
                    // as f64. Let the host recover the original token's type.
                    if f.abs() >= (1u64 << 63) as f64 || (f == 0.0 && f.is_sign_negative()) {
                        self.ambiguous.set(true);
                    }
                    PyFloat_FromDouble(f)
                }
                Atom::Str(v) => PyUnicode_FromStringAndSize(v.as_ptr(), v.len() as isize),
                Atom::Object => PyDict_New(),
                Atom::Array => PyList_New(0),
            }
        })
    }
    fn put(&self, d: &Py, key: Py, v: Py) -> Result<()> {
        if unsafe { PyDict_SetItem(d.0, key.0, v.0) } == 0 {
            Ok(())
        } else {
            Err(Error)
        }
    }
    fn push(&self, l: &Py, _: u32, v: Py) -> Result<()> {
        if unsafe { PyList_Append(l.0, v.0) } == 0 {
            Ok(())
        } else {
            Err(Error)
        }
    }
    fn payload(&self, b: &[u8]) -> Result<Py> {
        let result = fadews_json::parse(self, b);
        if self.ambiguous.replace(false) && result.is_ok() {
            drop(result);
            Py::new(unsafe { fadews_python_loads(b.as_ptr(), b.len() as isize) })
        } else {
            result
        }
    }
}
#[unsafe(no_mangle)]
unsafe extern "C" fn fadews_decode_py(body: *const u8, n: usize, ctx: *const u8, m: usize) -> Ptr {
    let h = Python {
        ambiguous: Cell::new(false),
    };
    let b = unsafe { super::region(body, n) };
    let v = if ctx.is_null() {
        h.payload(b)
    } else {
        fadews_json::event(&h, b, unsafe { super::region(ctx, m) })
    };
    v.map_or(null_mut(), |p| {
        let ptr = p.0;
        mem::forget(p);
        ptr
    })
}
