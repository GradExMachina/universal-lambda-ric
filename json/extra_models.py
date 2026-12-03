"""Host-side records for already-normalized JSON, in schema dependency order."""


def render_more(records, type_name):
    r = []
    perl = ["use strict;", "use warnings;"]
    jl = ["module LambdaModel"]
    dart = []
    zig = ['const std = @import("std");']
    for rec in records:
        name, fields, generic = rec["name"], rec["fields"], rec["generic"]
        dt = name + ("<T>" if generic else "")
        dart.append(f"class {dt} {{")
        jl.append(f"struct {name}" + ("{T}" if generic else ""))
        if generic:
            zig.extend(
                [f"pub fn {name}(comptime T: type) type {{", "    return struct {"]
            )
        else:
            zig.append(f"pub const {name} = struct {{")
        r.extend([f"ric_{name} <- function(x) {{", "  structure(list("])
        perl.extend(
            [
                f"package LambdaModel::{name};",
                "sub from_hash {",
                "    my ($cls, $x) = @_;",
                "    return bless {",
            ]
        )
        params, d_exprs, j_exprs = [], [], []
        for field, ty in fields:
            dart_type = type_name(ty, "dart")
            dart.append(f"  final {dart_type} {field};")
            jl.append(f"    {field}::{type_name(ty, 'jl')}")
            indent = "        " if generic else "    "
            zig.append(f"{indent}{field}: {type_name(ty, 'zig')},")
            params.append("this." + field)
            dx = f"x['{field}']"
            jx = f'x["{field}"]'
            rx = f'x[["{field}"]]'
            px = "$x->{" + field + "}"
            optional = isinstance(ty, dict) and "Optional" in ty
            inner = ty["Optional"] if optional else ty
            nested = inner.get("Named") if isinstance(inner, dict) else None
            if nested and nested != "T":
                dp = f"{dx} == null ? null : " if optional else ""
                jp = f"isnothing({jx}) ? nothing : " if optional else ""
                rp = f"if (is.null({rx})) NULL else " if optional else ""
                pp = f"!defined({px}) ? undef : " if optional else ""
                dx = f"{dp}{nested}.fromJson({dx} as Map<String, dynamic>)"
                jx = f"{jp}{nested}({jx})"
                rx = f"{rp}ric_{nested}({rx})"
                px = f"{pp}LambdaModel::{nested}->from_hash({px})"
            elif inner == "Map":
                dx = f"Map<String, String>.from({dx} as Map)"
            elif nested == "T":
                dx = f"decode({dx})"
            else:
                dx = f"{dx} as {dart_type}"
            d_exprs.append(f"    {dx},")
            j_exprs.append(f"    {jx},")
            r.append(f"    {field} = {rx},")
            perl.append(f"        {field} => {px},")
        dart.append(f"  {name}({', '.join(params)});")
        decode = ", T Function(dynamic) decode" if generic else ""
        dart.append(
            f"  factory {name}.fromJson(Map<String, dynamic> x{decode}) => {dt}("
        )
        dart.extend([*d_exprs, "  );", "}", ""])
        jl.extend(["end", f"{name}(x::AbstractDict) = {name}(", *j_exprs, ")", ""])
        zig.extend(["    };", "}"] if generic else ["};"])
        r[-1] = r[-1].removesuffix(",")
        r.extend([f'  ), class = "ric_{name}")', "}", ""])
        perl.extend(["    }, $cls;", "}", ""])
    yield "model.dart", dart[:-1]
    yield "Model.jl", jl + ["end"]
    yield "model.R", r[:-1]
    yield "LambdaModel.pm", perl + ["1;"]
    yield "model.zig", zig
