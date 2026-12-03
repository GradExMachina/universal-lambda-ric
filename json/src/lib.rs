// SPDX-License-Identifier: Apache-2.0
#![no_std]
extern crate alloc;
extern crate self as fadews_json;
pub use fadews_bind::Bind;

use alloc::{collections::BTreeMap, string::String};
use core::fmt;
use serde::de::{DeserializeSeed, Error as DeError, MapAccess, SeqAccess, Visitor};

mod types;
pub use types::*;

#[derive(Clone, Copy, Debug)]
pub struct Error;
pub type Result<T> = core::result::Result<T, Error>;

pub enum Atom<'a> {
    Null,
    Bool(bool),
    Int(i64),
    Uint(u64),
    Float(f64),
    Str(&'a str),
    Object,
    Array,
}
pub trait Host: Sized {
    type Value;
    fn atom(&self, atom: Atom<'_>) -> Result<Self::Value>;
    fn put(&self, obj: &Self::Value, key: Self::Value, value: Self::Value) -> Result<()>;
    fn push(&self, arr: &Self::Value, idx: u32, value: Self::Value) -> Result<()>;
    fn typed_uint(&self, n: u64) -> Result<Self::Value> {
        self.atom(Atom::Uint(n))
    }
    fn payload(&self, bytes: &[u8]) -> Result<Self::Value> {
        parse(self, bytes)
    }
}

#[derive(Clone, Copy, serde::Serialize)]
pub enum Type {
    Text,
    UInt,
    Int,
    Map,
    Optional(&'static Type),
    Named(&'static str),
}
#[derive(serde::Serialize)]
pub struct Record {
    pub name: &'static str,
    pub fields: &'static [(&'static str, Type)],
    pub generic: bool,
}

pub trait Project {
    const TYPE: Type;
    fn project<H: Host>(&self, h: &H) -> Result<H::Value>;
}

impl Project for String {
    const TYPE: Type = Type::Text;
    fn project<H: Host>(&self, h: &H) -> Result<H::Value> {
        h.atom(Atom::Str(self))
    }
}
impl Project for u64 {
    const TYPE: Type = Type::UInt;
    fn project<H: Host>(&self, h: &H) -> Result<H::Value> {
        h.typed_uint(*self)
    }
}
impl Project for i32 {
    const TYPE: Type = Type::Int;
    fn project<H: Host>(&self, h: &H) -> Result<H::Value> {
        h.atom(Atom::Int(i64::from(*self)))
    }
}
impl<T: Project> Project for Option<T> {
    const TYPE: Type = Type::Optional(&T::TYPE);
    fn project<H: Host>(&self, h: &H) -> Result<H::Value> {
        match self {
            Some(v) => v.project(h),
            None => h.atom(Atom::Null),
        }
    }
}
impl Project for BTreeMap<String, String> {
    const TYPE: Type = Type::Map;
    fn project<H: Host>(&self, h: &H) -> Result<H::Value> {
        let map = h.atom(Atom::Object)?;
        for (k, v) in self {
            h.put(&map, k.project(h)?, v.project(h)?)?;
        }
        Ok(map)
    }
}

pub struct Payload<'a>(pub &'a [u8]);
impl Project for Payload<'_> {
    const TYPE: Type = Type::Named("T");
    fn project<H: Host>(&self, h: &H) -> Result<H::Value> {
        h.payload(self.0)
    }
}

pub fn event<H: Host>(h: &H, bytes: &[u8], context: &[u8]) -> Result<H::Value> {
    let context = serde_json::from_slice::<Context>(context).map_err(|_| Error)?;
    LambdaEvent {
        payload: Payload(bytes),
        context,
    }
    .project(h)
}

pub fn parse<H: Host>(h: &H, bytes: &[u8]) -> Result<H::Value> {
    let mut de = serde_json::Deserializer::from_slice(bytes);
    let obj = Builder(h).deserialize(&mut de).map_err(|_| Error)?;
    de.end().map_err(|_| Error)?;
    Ok(obj)
}

struct Builder<'a, H>(&'a H);
fn host_error<E: DeError>(_: Error) -> E {
    E::custom("host conversion failed")
}
impl<'de, H: Host> DeserializeSeed<'de> for Builder<'_, H> {
    type Value = H::Value;
    fn deserialize<D: serde::Deserializer<'de>>(
        self,
        d: D,
    ) -> core::result::Result<Self::Value, D::Error> {
        d.deserialize_any(self)
    }
}
impl<'de, H: Host> Visitor<'de> for Builder<'_, H> {
    type Value = H::Value;
    fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("JSON")
    }
    fn visit_unit<E: DeError>(self) -> core::result::Result<H::Value, E> {
        self.0.atom(Atom::Null).map_err(host_error)
    }
    fn visit_bool<E: DeError>(self, v: bool) -> core::result::Result<H::Value, E> {
        self.0.atom(Atom::Bool(v)).map_err(host_error)
    }
    fn visit_i64<E: DeError>(self, v: i64) -> core::result::Result<H::Value, E> {
        self.0.atom(Atom::Int(v)).map_err(host_error)
    }
    fn visit_u64<E: DeError>(self, v: u64) -> core::result::Result<H::Value, E> {
        self.0.atom(Atom::Uint(v)).map_err(host_error)
    }
    fn visit_f64<E: DeError>(self, v: f64) -> core::result::Result<H::Value, E> {
        self.0.atom(Atom::Float(v)).map_err(host_error)
    }
    fn visit_str<E: DeError>(self, v: &str) -> core::result::Result<H::Value, E> {
        self.0.atom(Atom::Str(v)).map_err(host_error)
    }
    fn visit_seq<A: SeqAccess<'de>>(self, mut a: A) -> core::result::Result<H::Value, A::Error> {
        let arr = self.0.atom(Atom::Array).map_err(host_error)?;
        let mut i = 0u32;
        while let Some(v) = a.next_element_seed(Builder(self.0))? {
            self.0.push(&arr, i, v).map_err(host_error)?;
            i = i
                .checked_add(1)
                .ok_or_else(|| A::Error::custom("array too large"))?;
        }
        Ok(arr)
    }
    fn visit_map<A: MapAccess<'de>>(self, mut a: A) -> core::result::Result<H::Value, A::Error> {
        let obj = self.0.atom(Atom::Object).map_err(host_error)?;
        while let Some(k) = a.next_key_seed(Builder(self.0))? {
            let v = a.next_value_seed(Builder(self.0))?;
            self.0.put(&obj, k, v).map_err(host_error)?;
        }
        Ok(obj)
    }
}
