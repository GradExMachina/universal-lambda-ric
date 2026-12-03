use lambda_runtime::{Error, LambdaEvent, service_fn};
use serde_json::Value;

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Error> {
    lambda_runtime::run(service_fn(|e: LambdaEvent<Value>| async move {
        let ops = e.payload["InitialExecutionState"]["Operations"]
            .as_array()
            .unwrap();
        Ok::<usize, Error>(
            ops.len()
                + ops
                    .iter()
                    .filter_map(|op| op.get("StepDetails"))
                    .map(|s| s["Result"].as_str().unwrap().len())
                    .sum::<usize>(),
        )
    }))
    .await
}
