use fadews_json::{Context, LambdaEvent};
use fadews_lambda_ric_core::{Client, Event};
use serde_json::Value;
use std::{env, fs, time::Instant};

fn total(d: &Value) -> usize {
    let ops = d["InitialExecutionState"]["Operations"].as_array().unwrap();
    ops.len()
        + ops
            .iter()
            .filter_map(|op| op.get("StepDetails"))
            .map(|s| s["Result"].as_str().unwrap().len())
            .sum::<usize>()
}

fn main() {
    let args: Vec<_> = env::args().collect();
    let case = args[1].as_str();
    let n: usize = args[2].parse().unwrap();
    if case == "replay" {
        let mut c = Client::new(&env::var("AWS_LAMBDA_RUNTIME_API").unwrap(), "rust").unwrap();
        let mut event = Event::default();
        for _ in 0..n {
            c.poll(&mut event).unwrap();
            let d: Value = serde_json::from_slice(event.body()).unwrap();
            c.respond(event.reply(), total(&d).to_string().as_bytes())
                .unwrap();
        }
        return;
    }
    let bytes = fs::read(&args[3]).unwrap();
    let mut samples = Vec::new();
    for _ in 0..n {
        let t = Instant::now();
        if case == "context" {
            let e = LambdaEvent {
                context: serde_json::from_slice::<Context>(&bytes).unwrap(),
                payload: serde_json::from_slice::<Value>(b"null").unwrap(),
            };
            std::hint::black_box(&e);
            samples.push(t.elapsed().as_nanos());
            assert_eq!(e.context.identity.unwrap().identity_pool_id, "pool");
            assert!(e.payload.is_null());
        } else {
            let d: Value = serde_json::from_slice(&bytes).unwrap();
            samples.push(t.elapsed().as_nanos());
            if case == "objects" {
                assert_eq!(d[9999]["id"], 9999);
            } else {
                assert_eq!(total(&d), 41 + 32 * 180226);
            }
        }
    }
    println!("{samples:?}");
}
