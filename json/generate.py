"""Render the schemas emitted by #[derive(Bind)] in dependency order."""

import argparse
import json
from pathlib import Path
import re
import subprocess
from extra_models import render_more

OUT = Path(__file__).parent / "generated"
SCALARS = {
    # Text, UInt, Int, Map, Optional
    "dart": ("String", "int", "int", "Map<String, String>", "{}?"),
    "jl": ("String", "UInt64", "Int32", "Dict{String,String}", "Union{{Nothing,{}}}"),
    "zig": ("[]const u8", "u64", "i32", "std.json.ArrayHashMap([]const u8)", "?{}"),
    "swift": ("String", "UInt64", "Int32", "[String: String]", "{}?"),
    "ts": ("string", "number", "number", "Record<string, string>", "{} | null"),
    "py": ("str", "int", "int", "dict[str, str]", "{} | None"),
    "go": ("string", "uint64", "int32", "map[string]string", "*{}"),
    "cpp": (
        "std::string",
        "std::uint64_t",
        "std::int32_t",
        "std::map<std::string, std::string>",
        "std::optional<{}>",
    ),
    "cs": ("string", "ulong", "int", "Dictionary<string, string>", "{}?"),
}


def type_name(ty, lang):
    if isinstance(ty, str):
        return SCALARS[lang][["Text", "UInt", "Int", "Map"].index(ty)]
    if "Optional" in ty:
        return SCALARS[lang][-1].format(type_name(ty["Optional"], lang))
    return ty["Named"]


def pascal(field):
    return "".join(p[0].upper() + p[1:] for p in field.split("_"))


def render(records):
    ts, py, go, cs, cpp, rb = (
        [],
        ["from typing import Generic, TypedDict, TypeVar", 'T = TypeVar("T")'],
        ["package model"],
        [
            "#nullable enable",
            "using System.Text.Json.Serialization;",
            "using System.Collections.Generic;",
            "namespace Fadews.Model;",
        ],
        [
            "#pragma once",
            "#include <cstdint>",
            "#include <map>",
            "#include <optional>",
            "#include <string>",
            "#ifdef FADEWS_NLOHMANN_MODEL",
            "#include <nlohmann/json.hpp>",
            "#endif",
            "namespace fadews::model {",
        ],
        ["module Fadews", "  module Model"],
    )
    swift = []
    for r in records:
        name, fields, generic = r["name"], r["fields"], r["generic"]
        if not all(re.fullmatch(r"[a-zA-Z][a-zA-Z0-9_]*", k) for k, _ in fields):
            raise ValueError(f"unsupported field name in {name}")
        parameter = "<T>" if generic else ""
        swift.extend(
            ["", f"public struct {name}{'<T: Codable>' if generic else ''}: Codable {{"]
        )
        for k, ty in fields:
            swift.append(f"    public let {k}: {type_name(ty, 'swift')}")
        swift.append("}")
        ts.extend(["", f"export interface {name}{parameter} {{"])
        py.extend(
            ["", "", f"class {name}(TypedDict{', Generic[T]' if generic else ''}):"]
        )
        go.extend(["", f"type {name}{'[T any]' if generic else ''} struct {{"])
        cs.extend(["", f"public sealed record {name}{parameter}("])
        cpp.append("")
        if generic:
            cpp.append("template<class T>")
        cpp.append(f"struct {name} {{")
        names = ", ".join(":" + k for k, _ in fields)
        rb.extend(
            [
                "",
                f"    {name} = Data.define({names}) do",
                "      def self.from_h(h)",
                "        new(",
            ]
        )
        for i, (k, ty) in enumerate(fields):
            last = i == len(fields) - 1
            comma = "" if last else ","
            ts.append(f"  {k}: {type_name(ty,'ts')};")
            py.append(f"    {k}: {type_name(ty,'py')}")
            go.append(f'\t{pascal(k)} {type_name(ty,"go")} `json:"{k}"`')
            cs.append(
                f'    [property: JsonPropertyName("{k}")] {type_name(ty,"cs")} {pascal(k)}{comma}'
            )
            cpp.append(f"    {type_name(ty,'cpp')} {k}{{}};")
            val = f'h.fetch("{k}")'
            if isinstance(ty, dict):
                raw = ty.get("Optional", ty)
                if isinstance(raw, dict) and raw.get("Named") not in (None, "T"):
                    expr = f'{raw["Named"]}.from_h({val})'
                    val = f"{val} && {expr}" if "Optional" in ty else expr
            rb.append(f"          {val}{comma}")
        ts.append("}")
        go.append("}")
        cs[-1] += ");"
        cpp.extend(["};", "#ifdef FADEWS_NLOHMANN_MODEL"])
        if generic:
            cpp.append("template<class T>")
        cpp.append(
            f"inline void from_json(const nlohmann::json& j, {name}{parameter}& v) {{"
        )
        for k, ty in fields:
            item = f'j.at("{k}")'
            if isinstance(ty, dict) and "Optional" in ty:
                cpp.extend(
                    [
                        f"    if ({item}.is_null()) v.{k}.reset();",
                        f"    else {item}.get_to(v.{k}.emplace());",
                    ]
                )
            else:
                cpp.append(f"    {item}.get_to(v.{k});")
        cpp.extend(["}", "#endif"])
        rb.extend(["        )", "      end", "    end"])
    cpp.append("}")
    rb.extend(["  end", "end"])
    ts.extend(
        [
            "",
            "export type JsonPoll = { headers: Record<string, string | number> } & ({ payload: unknown } | { body: Uint8Array });",
            "export function receiveJson(): Promise<JsonPoll>;",
            "export function parseJson(body: Uint8Array): unknown;",
            "export function parseEvent(body: Uint8Array, context: Uint8Array): LambdaEvent<unknown>;",
        ]
    )
    for filename, lines in [
        ("ric.d.ts", ts),
        ("model.py", py),
        ("model.go", go),
        ("Model.cs", cs),
        ("Model.swift", swift),
        ("model.hpp", cpp),
        ("model.rb", rb),
        *render_more(records, type_name),
    ]:
        comment = "#" if filename.endswith((".rb", ".py", ".jl", ".pm", ".R")) else "//"
        content = (
            comment
            + " Generated by json/generate.py from Rust.\n"
            + "\n".join(lines)
            + "\n"
        )
        if filename.endswith(".go"):
            content = subprocess.check_output("gofmt", input=content, text=True)
        yield filename, content


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    schema = subprocess.check_output(
        ["cargo", "run", "--locked", "-q", "-p", "fadews-json", "--example", "schema"]
    )
    OUT.mkdir(exist_ok=True)
    for name, body in render(json.loads(schema)):
        path = OUT / name
        if args.check:
            if path.read_text() != body:
                raise SystemExit(f"stale declaration in {path}")
        else:
            path.write_text(body)
