use bytes::Bytes;
use fadews_lambda_ric_core::{Client, Error as ApiError, Event, Field};
use futures_util::{Stream, StreamExt};
use http::{HeaderMap, HeaderName, HeaderValue};
use lambda_runtime::{Config, Context, Diagnostic, Error, LambdaEvent};
use lambda_runtime::{FunctionResponse, IntoFunctionResponse, Service};
use serde::{Serialize, de::DeserializeOwned};
use std::sync::Arc;

fn decode<T: DeserializeOwned>(
    event: &Event,
    config: Arc<Config>,
) -> Result<LambdaEvent<T>, Error> {
    let mut headers = HeaderMap::new();
    for field in Field::ALL {
        let v = event.header(field);
        if !v.is_empty() {
            headers.insert(
                HeaderName::from_bytes(field.key().to_bytes())?,
                HeaderValue::from_bytes(v)?,
            );
        }
    }
    if event.header(Field::Deadline).is_empty() {
        return Err("Missing Lambda deadline".into());
    }
    let id = std::str::from_utf8(event.header(Field::RequestId))?;
    let ctx = Context::new(id, config, &headers)?;
    Ok(LambdaEvent::new(serde_json::from_slice(event.body())?, ctx))
}

fn api(e: ApiError) -> Error {
    format!("Runtime API error {e:?}").into()
}

/// Run a serial Tower service. Poll, POST and stream writes block the calling thread.
pub async fn run<T, U, B, S, D, E, H>(
    mut handler: H,
    before: impl FnOnce() -> Result<(), ApiError>,
    after: impl FnOnce([u8; 32]) -> Result<(), ApiError>,
) -> Result<(), Error>
where
    T: DeserializeOwned,
    H: Service<LambdaEvent<T>, Response = U>,
    H::Error: Into<Diagnostic>,
    U: IntoFunctionResponse<B, S>,
    B: Serialize,
    S: Stream<Item = Result<D, E>> + Unpin,
    D: Into<Bytes>,
    E: Into<Error>,
{
    let config = Arc::new(Config::from_env());
    let mut client =
        Client::new(&std::env::var("AWS_LAMBDA_RUNTIME_API")?, "fadews-rust/0.1").map_err(api)?;
    client
        .snapstart(
            &std::env::var("AWS_LAMBDA_INITIALIZATION_TYPE").unwrap_or_default(),
            before,
            after,
        )
        .map_err(api)?;
    let mut event = Event::default();
    loop {
        client.poll(&mut event).map_err(api)?;
        let result: Result<FunctionResponse<B, S>, Diagnostic> = async {
            let input = decode(&event, config.clone()).map_err(Diagnostic::from)?;
            std::future::poll_fn(|ctx| handler.poll_ready(ctx))
                .await
                .map_err(Into::into)?;
            handler
                .call(input)
                .await
                .map(IntoFunctionResponse::into_response)
                .map_err(Into::into)
        }
        .await;
        let failure = match result {
            Err(err) => err,
            Ok(FunctionResponse::BufferedResponse(value)) => match serde_json::to_vec(&value) {
                Ok(data) => {
                    client.respond(event.reply(), &data).map_err(api)?;
                    continue;
                }
                Err(err) => Diagnostic::from(Error::from(err)),
            },
            Ok(FunctionResponse::StreamingResponse(mut response)) => {
                response
                    .metadata_prelude
                    .headers
                    .entry(http::header::CONTENT_TYPE)
                    .or_insert(HeaderValue::from_static("application/octet-stream"));
                match serde_json::to_vec(&response.metadata_prelude) {
                    Err(err) => Diagnostic::from(Error::from(err)),
                    Ok(prelude) => {
                        let mut reply = event.reply();
                        reply.content_type = b"application/vnd.awslambda.http-integration-response";
                        let mut out = client.stream(reply).map_err(api)?;
                        out.write(&prelude).map_err(api)?;
                        out.write(&[0; 8]).map_err(api)?;
                        let mut trailer = None;
                        while let Some(chunk) = response.stream.next().await {
                            match chunk {
                                Ok(bytes) => out.write(&bytes.into()).map_err(api)?,
                                Err(err) => {
                                    let err: Error = err.into();
                                    trailer = Some(serde_json::to_vec(&Diagnostic::from(err))?);
                                    break;
                                }
                            }
                        }
                        out.finish(
                            trailer
                                .as_deref()
                                .map(|b| (b"Runtime.StreamError".as_slice(), b)),
                        )
                        .map_err(api)?;
                        continue;
                    }
                }
            }
        };
        client
            .invocation_error(
                event.reply(),
                &serde_json::to_vec(&failure)?,
                b"Rust.Error",
                b"",
            )
            .map_err(api)?;
    }
}
