// SPDX-License-Identifier: Apache-2.0
use fadews_lambda_ric_core::{Client, Error, Event, Field, Phase};
use std::io::Read;

fn main() -> Result<(), Error> {
    let mut client = Client::new(&std::env::var("AWS_LAMBDA_RUNTIME_API").unwrap(), "rust")?;
    if let Ok(mode) = std::env::var("SNAP_TEST") {
        client.snapstart(
            &std::env::var("AWS_LAMBDA_INITIALIZATION_TYPE").unwrap(),
            || {
                println!("before");
                if mode == "before" {
                    Err(Error::InvalidState)
                } else {
                    Ok(())
                }
            },
            |seed| {
                println!("after {:?}", &seed[..8]);
                if mode == "after" {
                    Err(Error::InvalidState)
                } else {
                    Ok(())
                }
            },
        )?;
        println!("ready");
        return Ok(());
    }
    client.lifecycle_error(Phase::Init, b"Init", b"{}")?;
    client.restore_next()?;
    client.lifecycle_error(Phase::Restore, b"Restore", b"{}")?;
    let mut event = Event::default();
    for attempt in 1..=4 {
        client.poll(&mut event)?;
        assert_eq!(event.header(Field::Tenant), b"tenant");
        assert_eq!(event.deadline_ms(), 1900000000000);
        assert_eq!(event.header(Field::Trace), b"trace-123");
        assert_eq!(event.header(Field::Arn), b"arn:example");
        assert_eq!(event.header(Field::Context), b"context");
        assert_eq!(event.header(Field::Identity), b"identity");
        let mut reply = event.reply();
        if attempt == 2 {
            client.invocation_error(reply, b"{}", b"Handler", b"trace")?;
            continue;
        }
        reply.content_type = event.header(Field::ContentType);
        if attempt == 1 {
            client.respond(reply, event.body())?;
            continue;
        }
        let mut stream = client.stream(reply)?;
        stream.write(b"first")?;
        std::io::stdin().read_exact(&mut [0]).unwrap();
        if attempt == 3 {
            stream.write(b"")?;
            for _ in 0..4 {
                stream.write(event.body())?;
            }
            stream.finish(None)?;
        } else {
            stream.finish(Some((b"Midstream", b"{}")))?;
        }
    }
    Ok(())
}
