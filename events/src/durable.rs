// SPDX-License-Identifier: Apache-2.0
use serde::Deserialize;
use serde_json::{Map, Value};

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
pub struct Invocation {
    pub durable_execution_arn: String,
    pub checkpoint_token: String,
    pub initial_execution_state: Option<State>,
    #[serde(default)]
    pub updated_operation_ids: Vec<String>,
    #[serde(flatten)]
    pub other: Map<String, Value>,
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
pub struct State {
    #[serde(default)]
    pub operations: Vec<Map<String, Value>>,
    pub next_marker: Option<String>,
    #[serde(flatten)]
    pub other: Map<String, Value>,
}
