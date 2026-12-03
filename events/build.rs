// SPDX-License-Identifier: Apache-2.0
use std::{collections::BTreeSet, env, fmt::Write, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-changed=models.txt");
    println!("cargo:rerun-if-env-changed=RIC_EVENT_MODELS");
    let mut names: BTreeSet<_> = include_str!("models.txt").lines().collect();
    names.insert("durable::Invocation");
    let models = env::var("RIC_EVENT_MODELS").ok();
    if let Some(selected) = &models {
        let selection: BTreeSet<_> = selected.split(',').map(str::trim).collect();
        for name in &selection {
            assert!(names.contains(name), "unknown event model {name}");
        }
        names.retain(|name| selection.contains(name));
    }
    let mut code = String::from("#[allow(deprecated)]\nstatic CHECKS: &[(&str, Check)] = &[\n");
    for name in names {
        let arg = match name {
            "cloudwatch_events::macie::Alert"
            | "cognito::CognitoEventUserPoolsHeader"
            | "sns::SnsEventObj"
            | "sns::SnsMessageObj"
            | "sns::SnsRecordObj"
            | "sqs::SqsApiEventObj"
            | "sqs::SqsApiMessageObj"
            | "sqs::SqsEventObj"
            | "sqs::SqsMessageObj" => "<serde_json::Value>",
            _ => "",
        };
        writeln!(code, "({name:?}, check::<{name}{arg}>),").unwrap();
    }
    code.push_str("];\n");
    fs::write(
        PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("checks.rs"),
        code,
    )
    .unwrap();
}
