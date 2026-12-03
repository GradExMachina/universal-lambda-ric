// SPDX-License-Identifier: Apache-2.0
use heck::ToLowerCamelCase;
use proc_macro::TokenStream;
use quote::quote;
use syn::{Data, DeriveInput, Fields, LitStr, parse_macro_input, parse_quote};

/// Share a record's canonical serde field names between generated host
/// constructors and language declarations. Reject unhandled layout attributes.
#[proc_macro_derive(Bind)]
pub fn bind(input: TokenStream) -> TokenStream {
    let input = parse_macro_input!(input as DeriveInput);
    expand(input).unwrap_or_else(|e| e.to_compile_error().into())
}

fn expand(input: DeriveInput) -> syn::Result<TokenStream> {
    let name = &input.ident;
    let Data::Struct(ref data) = input.data else {
        return Err(syn::Error::new_spanned(name, "Bind requires a struct"));
    };
    let Fields::Named(ref fields) = data.fields else {
        return Err(syn::Error::new_spanned(name, "Bind requires named fields"));
    };
    let mut camel = false;
    for attr in input.attrs.iter().filter(|a| a.path().is_ident("serde")) {
        attr.parse_nested_meta(|m| {
            if m.path.is_ident("rename_all") && m.value()?.parse::<LitStr>()?.value() == "camelCase"
            {
                camel = true;
                Ok(())
            } else {
                Err(m.error("unsupported Bind container rule"))
            }
        })?;
    }
    let mut schema = vec![];
    let mut assignments = vec![];
    for f in &fields.named {
        let field = f.ident.as_ref().unwrap();
        let ty = &f.ty;
        let mut key = field.to_string();
        if camel {
            key = key.to_lower_camel_case();
        }
        for attr in f.attrs.iter().filter(|a| a.path().is_ident("serde")) {
            attr.parse_nested_meta(|m| {
                if m.path.is_ident("alias") {
                    let _: LitStr = m.value()?.parse()?;
                } else if m.path.is_ident("rename") {
                    key = m.value()?.parse::<LitStr>()?.value();
                } else if !m.path.is_ident("default") {
                    return Err(m.error("unsupported Bind field rule"));
                }
                Ok(())
            })?;
        }
        schema.push(quote! { (#key, <#ty as Project>::TYPE) });
        assignments.push(quote! {
            h.put(&record, h.atom(Atom::Str(#key))?, self.#field.project(h)?)?;
        });
    }
    let mut generics = input.generics;
    let generic = !generics.params.is_empty();
    if generic && (generics.params.len() != 1 || generics.type_params().count() != 1) {
        return Err(syn::Error::new_spanned(
            name,
            "Bind supports one payload type parameter",
        ));
    }
    for p in generics.type_params_mut() {
        p.bounds.push(parse_quote!(Project));
    }
    let (params, args, bounds) = generics.split_for_impl();
    Ok(quote! {
        const _: () = {
        use ::fadews_json::{Project,Type,Atom,Host,Record,Result};
        impl #params Project for #name #args #bounds {
            const TYPE: Type = Type::Named(stringify!(#name));
            fn project<H:Host>(&self, h:&H) -> Result<H::Value> {
                let record = h.atom(Atom::Object)?;
                #(#assignments)*
                Ok(record)
            }
        }
        impl #params #name #args #bounds {
            pub const RECORD: Record = Record {
                name: stringify!(#name), generic: #generic, fields: &[#(#schema),*],
            };
        }
        };
    }
    .into())
}
