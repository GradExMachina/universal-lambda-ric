// SPDX-License-Identifier: Apache-2.0
//! Use Serde's own derive parser to read wire names, aliases and defaults.
use quote::ToTokens;
use serde_derive_internals::{Ctxt, Derive, ast};
use serde_json::{Value, json};
use std::{env, fs, path::Path};
use syn::{GenericArgument, Item, PathArguments, Type};

fn shape(ty: &Type) -> Value {
    if let Type::Path(p) = ty {
        let last = p.path.segments.last().unwrap();
        let mut args = vec![json!(last.ident.to_string())];
        if let PathArguments::AngleBracketed(a) = &last.arguments {
            for arg in &a.args {
                if let GenericArgument::Type(t) = arg {
                    args.push(shape(t));
                }
            }
        }
        Value::Array(args)
    } else {
        json!(["Value"])
    }
}

fn describe(d: &syn::DeriveInput) -> Value {
    // Custom Deserialize implementations may have unrelated wire shapes.
    let derived = d.attrs.iter().any(|a| {
        a.path().is_ident("derive") && a.to_token_stream().to_string().contains("Deserialize")
    });
    if !derived {
        return Value::Null;
    }
    let cx = Ctxt::new();
    let cont = ast::Container::from_ast(&cx, d, Derive::Deserialize, &syn::parse_quote!(__private));
    cx.check().unwrap();
    let cont = cont.unwrap();
    match cont.data {
        ast::Data::Struct(ast::Style::Struct, fields) => {
            let mut out = Vec::new();
            for f in fields {
                if f.attrs.skip_deserializing()
                    || f.original.attrs.iter().any(|a| a.path().is_ident("cfg"))
                {
                    continue;
                }
                // serde_with decodes the JSON inside a wire string for
                // SqsMessageObj and SnsMessageObj. Host views keep the string.
                let nested = f.original.attrs.iter().any(|a| {
                    a.path().is_ident("serde_as")
                        && a.to_token_stream().to_string().contains("JsonString")
                });
                let ty = if nested {
                    json!(["String"])
                } else {
                    shape(f.ty)
                };
                let names: Vec<_> = f.attrs.aliases().iter().map(|n| &n.value).collect();
                let custom = f
                    .attrs
                    .deserialize_with()
                    .map(|f| f.to_token_stream().to_string().replace(' ', ""));
                out.push(json!({
                    "field": f.original.ident.as_ref().unwrap().to_string(),
                    "names": names, "type": ty, "custom": custom,
                    "optional": !f.attrs.default().is_none() || !cont.attrs.default().is_none(),
                    "flatten": f.attrs.flatten(),
                }));
            }
            json!({"fields":out})
        }
        ast::Data::Enum(v) if v.iter().all(|v| matches!(v.style, ast::Style::Unit)) => {
            json!({"alias":["String"]})
        }
        _ => Value::Null,
    }
}

fn scan(path: &Path, module: &str) {
    for item in syn::parse_file(&fs::read_to_string(path).unwrap())
        .unwrap()
        .items
    {
        match item {
            Item::Mod(sub) if sub.content.is_none() => {
                let name = sub.ident.to_string();
                let mut file = path.parent().unwrap().join(&name);
                if file.is_dir() {
                    file.push("mod.rs");
                } else {
                    file.set_extension("rs");
                }
                if matches!(sub.vis, syn::Visibility::Public(_)) {
                    scan(&file, &format!("{module}{name}::"));
                } else if matches!(module, "s3::" | "kinesis::" | "vpc_lattice::") {
                    scan(&file, module); // re-exported by the parent
                }
            }
            Item::Struct(_) | Item::Enum(_) => {
                let d: syn::DeriveInput = syn::parse2(item.into_token_stream()).unwrap();
                if matches!(d.vis, syn::Visibility::Public(_)) {
                    println!("{}", json!([format!("{module}{}", d.ident), describe(&d)]));
                }
            }
            Item::Type(t) if matches!(t.vis, syn::Visibility::Public(_)) => {
                println!(
                    "{}",
                    json!([format!("{module}{}",t.ident), {"alias":shape(&t.ty)}])
                );
            }
            _ => {}
        }
    }
}

fn main() {
    let events = std::path::PathBuf::from(env::args_os().nth(1).expect("path to event/mod.rs"));
    scan(
        &events
            .parent()
            .unwrap()
            .parent()
            .unwrap()
            .join("time_window.rs"),
        "time_window::",
    );
    scan(&events, "");
    scan(
        Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/src/durable.rs")),
        "durable::",
    );
}
