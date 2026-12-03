// SPDX-License-Identifier: Apache-2.0
//! Minimal custom runtime. Build with cargo build --release --example bootstrap.
use fadews_lambda_ric_core::{Client, Error, Event, Field};

fn main() -> Result<(), Error> {
    let host = std::env::var("AWS_LAMBDA_RUNTIME_API").map_err(|_| Error::InvalidInput)?;
    let mut client = Client::new(&host, "fadews-rust/0.1")?;
    let mut event = Event::default();
    client.snapstart(
        &std::env::var("AWS_LAMBDA_INITIALIZATION_TYPE").unwrap_or_default(),
        || Ok(()),
        |_seed| Ok(()),
    )?;
    loop {
        client.poll(&mut event)?;
        let mut reply = event.reply();
        if !event.header(Field::ContentType).is_empty() {
            reply.content_type = event.header(Field::ContentType);
        }
        client.respond(reply, event.body())?;
    }
}
