// SPDX-License-Identifier: Apache-2.0
use universal_ric_events::{Context, decode, sqs::SqsEventObj};

#[derive(serde::Serialize, serde::Deserialize)]
struct Message {
    order: u64,
}

#[test]
fn nested_sqs_body() {
    let payload = br#"{"Records":[{"body":"{\"order\":123}"}]}"#;
    let context = Context {
        request_id: "r".into(),
        ..Context::default()
    };
    let event = decode::<SqsEventObj<Message>>(payload, context).unwrap();
    assert_eq!(event.context.request_id, "r");
    assert_eq!(event.payload.records[0].body.order, 123);
}
