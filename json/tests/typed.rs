use fadews_json::{Context, LambdaEvent};
#[test]
fn rust_context_roundtrip() {
    let c: Context = serde_json::from_slice(include_bytes!("context.json")).unwrap();
    let expected: serde_json::Value = serde_json::from_slice(include_bytes!("event.json")).unwrap();
    let e = LambdaEvent {
        context: c,
        payload: vec![1, 2, 3],
    };
    assert_eq!(serde_json::to_value(e).unwrap(), expected);
}

#[test]
fn external_record() {
    #[derive(fadews_json::Bind, serde::Serialize)]
    #[serde(rename_all = "camelCase")]
    struct Message {
        request_id: String,
        #[serde(rename = "count")]
        item_count: u64,
    }
    let keys = Message::RECORD
        .fields
        .iter()
        .map(|(key, _)| *key)
        .collect::<Vec<_>>();
    assert_eq!(keys, ["requestId", "count"]);
}
