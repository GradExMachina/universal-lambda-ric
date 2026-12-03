use futures_util::{Stream, stream};
use lambda_runtime::{Error, FunctionResponse, LambdaEvent, service_fn};
use serde_json::{Value, json};

async fn handler(
    event: LambdaEvent<Value>,
) -> Result<FunctionResponse<Value, impl Stream<Item = Result<Vec<u8>, Error>>>, Error> {
    let value = event.payload["value"].as_str().ok_or("missing value")?;
    if value == "fail" {
        return Err("fixture failure".into());
    }
    if value == "stream" {
        let chunks = stream::iter((0..128).map(|_| Ok(vec![b'a'; 65536])));
        return Ok(FunctionResponse::StreamingResponse(chunks.into()));
    }
    Ok(FunctionResponse::BufferedResponse(
        json!({"id":event.context.request_id, "n":value.len()}),
    ))
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Error> {
    universal_bootstrap::run(service_fn(handler), || Ok(()), |_| Ok(())).await
}
