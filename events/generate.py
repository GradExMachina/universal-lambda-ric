"""Generate open wire-shape hints. Rust Deserialize remains the model check."""

from collections import defaultdict
import json
import os
import shutil
import subprocess

from catalog import source, ROOT

OUT = ROOT.parent / "dist/events"
NULL = {"type": "null"}
TEXT = {"type": "string"}


def either(a, b):
    if not a or a == b:
        return a
    return {"anyOf": [a, b]}


class Schema:
    def __init__(self, models):
        self.models = models
        self.short = defaultdict(list)
        for key in models:
            self.short[key.split("::")[-1]].append(key)

    def shape(self, ty, path):
        k, *args = ty
        if k in {"String", "DateTime", "Base64Data", "Method"}:
            return TEXT
        if k == "bool":
            return {"type": "boolean"}
        if k in {"i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "usize"}:
            return {"type": "integer"}
        if k in {"f32", "f64"}:
            return {"type": "number"}
        if k == "Option":
            return either(self.shape(args[0], path), NULL)
        if k == "Vec":
            return {"type": "array", "items": self.shape(args[0], path)}
        if k in {"HashMap", "BTreeMap", "Map"} and len(args) == 2:
            return {"type": "object", "additionalProperties": self.shape(args[1], path)}
        target = path.rsplit("::", 1)[0] + "::" + k
        if target not in self.models:
            if len(self.short[k]) != 1:
                return {}
            target = self.short[k][0]
        return {"$ref": "#/$defs/" + target}

    def record(self, key):
        data = self.models[key]
        if data is None:
            return {}
        if "alias" in data:
            return self.shape(data["alias"], key)
        properties = {}
        required = []
        for f in data["fields"]:
            ty = f["type"]
            shape = self.shape(ty, key)
            if f["flatten"]:
                if "$ref" in shape:
                    nested = self.record(shape["$ref"].split("/")[-1])
                    properties.update(nested.get("properties", {}))
                    required.extend(nested.get("required", []))
                continue
            custom = f["custom"]
            if custom == "deserialize_nullish":
                shape = either(shape, NULL)
            elif custom == "deserialize_string_or_slice":
                shape = either(shape, TEXT)
            elif custom == "float_unix_epoch::deserialize":
                shape = {"type": "number"}
            elif custom and not custom.startswith("http_method::"):
                shape = {}
            for name in f["names"]:
                properties[name] = shape
                if not f["optional"] and ty[0] != "Option" and len(f["names"]) == 1:
                    required.append(name)
        return {"type": "object", "properties": properties, "required": required}


def symbol(name):
    return name.replace("::", "__")


def hint(s, py):
    if "$ref" in s:
        return symbol(s["$ref"].split("/")[-1])
    if "anyOf" in s:
        return " | ".join(dict.fromkeys(hint(t, py) for t in s["anyOf"]))
    t = s.get("type")
    if t == "array":
        v = hint(s["items"], py)
        return f"list[{v}]" if py else f"Array<{v}>"
    if t == "object":
        v = hint(s["additionalProperties"], py)
        return f"dict[str, {v}]" if py else f"Record<string, {v}>"
    return {
        None: ("unknown", "object"),
        "integer": ("number", "int"),
        "number": ("number", "float"),
        "boolean": ("boolean", "bool"),
        "null": ("null", "None"),
        "string": ("string", "str"),
    }[t][py]


def declarations(defs, models):
    ts = [
        'import type { LambdaEvent } from "./ric";',
        'import type { Buffer } from "node:buffer";',
    ]
    py = [
        "from typing import TypedDict, NotRequired, Literal, overload, TypeAlias",
        "from model import LambdaEvent",
    ]
    for name, s in defs.items():
        key = symbol(name)
        if "properties" not in s:
            ts.append(f"export type {key} = {hint(s,False)};")
            py.append(f"{key}: TypeAlias = {hint(s,True)}")
            continue
        ts.extend([f"export interface {key} {{", "  [key: string]: unknown;"])
        py.append(f"{key} = TypedDict('{key}', {{")
        for field, v in s["properties"].items():
            optional = field not in s["required"]
            ts.append(
                f"  {json.dumps(field)}{'?' if optional else ''}: {hint(v,False)};"
            )
            t = hint(v, True)
            py.append(
                f"    {field!r}: " + (f"NotRequired[{t}]" if optional else t) + ","
            )
        ts.append("}")
        py.append("})")
    ts.append("export interface Payloads {")
    for model in models:
        key = symbol(model)
        ts.append(f'  "{model}": {key};')
        if len(models) > 1:
            py.append("@overload")
        py.append(
            f'def parse_event(model: Literal["{model}"], payload: bytes, context: bytes) -> LambdaEvent[{key}]: ...'
        )
    ts.extend(
        [
            "}",
            "export function validate(model: keyof Payloads, payload: Buffer): void;",
            "export function parseEvent<M extends keyof Payloads>(model: M, payload: Buffer, context: Buffer): LambdaEvent<Payloads[M]>;",
        ]
    )
    py.append("def validate(model: str, payload: bytes) -> None: ...")
    for name, lines in [("events.d.cts", ts), ("aws_events.pyi", py)]:
        (OUT / name).write_text("\n".join(lines) + "\n")


def references(data):
    if isinstance(data, dict):
        if "$ref" in data:
            yield data["$ref"].split("/")[-1]
        for v in data.values():
            yield from references(v)
    elif isinstance(data, list):
        for v in data:
            yield from references(v)


def describe():
    wire = subprocess.check_output(
        [
            "cargo",
            "run",
            "--locked",
            "--manifest-path",
            str(ROOT / "Cargo.toml"),
            "--target-dir",
            "target/events",
            "--example",
            "fields",
            "--",
            str(source() / "event/mod.rs"),
        ]
    )
    return dict(json.loads(row) for row in wire.splitlines())


def main():
    data = describe()
    models = set((ROOT / "models.txt").read_text().splitlines()) | {
        "durable::Invocation"
    }
    assert models <= data.keys(), models - data.keys()
    schema = Schema(data)
    defs = {key: schema.record(key) for key in sorted(data)}
    chosen = os.getenv("RIC_EVENT_MODELS")
    if chosen:
        requested = {s.strip() for s in chosen.split(",")}
        assert requested <= models
        models = requested
        include = set()
        pending = list(models)
        while pending:
            name = pending.pop()
            if name not in include:
                include.add(name)
                pending.extend(references(defs[name]))
        defs = {name: defs[name] for name in sorted(include)}
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "wire.schema.json").write_text(json.dumps({"$defs": defs}, indent=2) + "\n")
    declarations(defs, sorted(models))
    shutil.copy(ROOT / "LICENSE-aws-lambda-events", OUT)
    for f in ("events.cjs", "aws_events.py"):
        shutil.copy(ROOT / "hosts" / f, OUT)
    for f in ("model.py", "ric.d.ts"):
        shutil.copy(ROOT.parent / "json/generated" / f, OUT)
    print(f"Generated wire hints for {len(models)} decoders in dist/events")


if __name__ == "__main__":
    main()
