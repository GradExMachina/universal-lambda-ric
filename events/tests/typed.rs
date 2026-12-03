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

#[test]
fn native_sqs_payload() {
    use universal_ric_events::{Parse, sqs::SqsEvent};
    let event = SqsEvent::parse(include_bytes!("../objects/tests/sqs.json")).unwrap();
    let msg = &event.records[0];
    assert_eq!(msg.body.as_deref(), Some("café"));
    assert_eq!(
        msg.message_attributes["probe"]
            .binary_value
            .as_ref()
            .unwrap()
            .0,
        [0, 255]
    );
    assert!(event.records[1].attributes.is_empty());
    assert!(SqsEvent::parse(b"{}").is_err());
}
