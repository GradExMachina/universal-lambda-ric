// SPDX-License-Identifier: Apache-2.0
// Copyright 2020 Amazon.com, Inc. or its affiliates. All Rights Reserved.
// Adapted from aws/aws-lambda-rust-runtime. Uses owned Config and BTreeMap,
// adds invocation_id and derives Bind. See json/README.md for provenance.
use super::*;
use serde::{Deserialize, Serialize};

#[derive(Bind, Deserialize, Serialize, Debug, Default)]
pub struct Config {
    pub function_name: String,
    pub memory: i32,
    pub version: String,
    pub log_stream: String,
    pub log_group: String,
}

#[derive(Bind, Deserialize, Serialize, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct ClientApplication {
    #[serde(alias = "installation_id")]
    pub installation_id: String,
    #[serde(alias = "app_title")]
    pub app_title: String,
    #[serde(alias = "app_version_name")]
    pub app_version_name: String,
    #[serde(alias = "app_version_code")]
    pub app_version_code: String,
    #[serde(alias = "app_package_name")]
    pub app_package_name: String,
}

#[derive(Bind, Deserialize, Serialize, Debug, Default)]
pub struct ClientContext {
    #[serde(default)]
    pub client: ClientApplication,
    #[serde(default)]
    pub custom: BTreeMap<String, String>,
    #[serde(default)]
    pub environment: BTreeMap<String, String>,
}

#[derive(Bind, Deserialize, Serialize, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct CognitoIdentity {
    #[serde(alias = "cognitoIdentityId", alias = "identity_id")]
    pub identity_id: String,
    #[serde(alias = "cognitoIdentityPoolId", alias = "identity_pool_id")]
    pub identity_pool_id: String,
}

#[derive(Bind, Deserialize, Serialize, Debug, Default)]
pub struct Context {
    pub request_id: String,
    pub deadline: u64,
    pub invoked_function_arn: String,
    pub xray_trace_id: Option<String>,
    pub client_context: Option<ClientContext>,
    pub identity: Option<CognitoIdentity>,
    pub tenant_id: Option<String>,
    pub env_config: Config,
    pub invocation_id: Option<String>,
}

#[derive(Bind, Deserialize, Serialize, Debug, Default)]
pub struct LambdaEvent<T> {
    pub payload: T,
    pub context: Context,
}

pub const RECORDS: &[Record] = &[
    Config::RECORD,
    ClientApplication::RECORD,
    ClientContext::RECORD,
    CognitoIdentity::RECORD,
    Context::RECORD,
    LambdaEvent::<Payload<'_>>::RECORD,
];
