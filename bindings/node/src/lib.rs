// SPDX-License-Identifier: Apache-2.0
#![no_std]
extern crate alloc;

mod addon;
#[path = "../../allocator.rs"]
mod allocator;
#[cfg(feature = "json")]
mod json;
mod napi;
