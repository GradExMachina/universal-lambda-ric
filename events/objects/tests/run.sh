#!/usr/bin/env bash
# Run from the repository root with the language toolchains on PATH.
set -euo pipefail
export LD_LIBRARY_PATH="$PWD/dist/objects:${LD_LIBRARY_PATH:-}"
export SAMPLE="$(cat events/objects/tests/sqs.json)"
out=dist/objects/tests
mkdir -p "$out"

cat >"$out/main.cpp" <<'EOF'
#include "sqs.hpp"
#include <cassert>
#include <cstdlib>
int main() {
    auto event = sqs::SqsEvent::parse(std::getenv("SAMPLE"));
    const auto& m = event.records[0];
    assert(m.body == "café" && m.message_attributes.at("probe").binary_value->at(1) == 255);
    assert(event.records[1].attributes.empty());
    try { sqs::SqsEvent::parse("{}"); return 1; }
    catch (const std::invalid_argument&) {}
}
EOF
c++ -std=c++17 -Wall -Wextra -Werror -Idist/objects "$out/main.cpp" -Ldist/objects -lric_objects -o "$out/cpp"
"$out/cpp"
cat >dist/objects/sqs_test.go <<'EOF'
package sqs
import ("testing"; "os")
func TestParse(t *testing.T) {
    event, err := ParseSqsEvent([]byte(os.Getenv("SAMPLE")))
    if err != nil { t.Fatal(err) }
    m := event.Records[0]
    if *m.Body != "café" || (*m.MessageAttributes["probe"].BinaryValue)[1] != 255 ||
       event.Records[1].Body != nil { t.Fatal("wrong value") }
    if _, err := ParseSqsEvent([]byte("{}")); err == nil { t.Fatal("expected error") }
}
EOF
go test dist/objects/sqs.go dist/objects/sqs_test.go

cat >"$out/main.swift" <<'EOF'
import Foundation
let event = try SqsEvent.parse(Data(ProcessInfo.processInfo.environment["SAMPLE"]!.utf8))
let m = event.records[0]
precondition(m.body == "café" && m.messageAttributes["probe"]!.binaryValue == Data([0,255]))
precondition(event.records[1].body == nil)
precondition((try? SqsEvent.parse(Data("{}".utf8))) == nil)
EOF
SwiftLinker=()
if command -v ld.lld >/dev/null; then SwiftLinker=(-use-ld=lld); fi
swiftc "${SwiftLinker[@]}" -import-objc-header dist/objects/ric_objects.h -Ldist/objects -lric_objects \
    dist/objects/Sqs.swift "$out/main.swift" -o "$out/swift"
"$out/swift"

cat >"$out/Test.csproj" <<'EOF'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0</TargetFramework><OutputType>Exe</OutputType></PropertyGroup>
  <ItemGroup><Compile Include="../Sqs.cs" /></ItemGroup>
</Project>
EOF
cat >"$out/Test.cs" <<'EOF'
using Sqs;
using System;
var e = SqsEvent.Parse(System.Text.Encoding.UTF8.GetBytes(Environment.GetEnvironmentVariable("SAMPLE")));
var m = e.Records[0];
if (m.Body != "café" || m.MessageAttributes["probe"].BinaryValue[1] != 255 || e.Records[1].Body != null)
    return 1;
try { SqsEvent.Parse("{}"u8.ToArray()); return 1; } catch (FormatException) { return 0; }
EOF
"$DOTNET" run --project "$out/Test.csproj" -c Release
pwsh -NoProfile -NonInteractive -Command '
  $ErrorActionPreference = "Stop"
  Add-Type -Path dist/objects/Sqs.cs
  $e = [Sqs.SqsEvent]::Parse([Text.Encoding]::UTF8.GetBytes($env:SAMPLE))
  $m = $e.Records[0]
  if ($m.Body -ne "café" -or $m.MessageAttributes["probe"].BinaryValue[1] -ne 255) { throw "bad parse" }
  try { [Sqs.SqsEvent]::Parse([byte[]]@()); throw "expected error" } catch [FormatException] {}
  exit 0'

cat >"$out/main.dart" <<'EOF'
import 'dart:typed_data';
import 'dart:io';
import '../sqs.dart';
void main() {
  final event = SqsEvent.parse(Uint8List.fromList(Platform.environment['SAMPLE']!.codeUnits));
  final m = event.records[0];
  if (m.body != 'café' || m.messageAttributes['probe']!.binaryValue![1] != 255 ||
      event.records[1].body != null) throw StateError('wrong value');
  try { SqsEvent.parse(Uint8List(0)); throw StateError('expected error'); }
  on FormatException {}
}
EOF
if [[ ! -f bindings/dart/.dart_tool/package_config.json ]]; then
    (cd bindings/dart && "$DART" pub get)
fi
"$DART" --packages=bindings/dart/.dart_tool/package_config.json "$out/main.dart"

cp events/objects/tests/sqs.json "$out/"
cat >"$out/test.zig" <<'EOF'
const std = @import("std");
const event = @import("sqs").SqsEvent;
test "SQS record" {
    const parsed = try event.parse(std.testing.allocator, @embedFile("sqs.json"));
    defer parsed.deinit();
    const m = parsed.value.records[0];
    try std.testing.expectEqualStrings("café", m.body.?);
    try std.testing.expectEqualSlices(u8, &.{0, 255}, m.message_attributes.get("probe").?.binary_value.?);
    try std.testing.expect(parsed.value.records[1].body == null);
    try std.testing.expectError(error.InvalidPayload, event.parse(std.testing.allocator, "{}"));
}
EOF
zig test -lc -Ldist/objects -lric_objects --dep sqs -Mroot="$out/test.zig" -Msqs=dist/objects/sqs.zig

ruby -r ./dist/objects/sqs.rb -e '
  e = Sqs::SqsEvent.parse(ENV.fetch("SAMPLE"))
  m = e.records.first
  raise unless m.is_a?(Sqs::SqsMessage) && m.body == "café" && e.records.last.body.nil?
  raise unless m.message_attributes["probe"].binary_value.bytes == [0,255]
  begin; Sqs::SqsEvent.parse("{}"); raise "expected error"; rescue ArgumentError; end'
Rscript --vanilla -e '
  source("dist/objects/sqs.R")
  e <- SqsEvent$parse(charToRaw(Sys.getenv("SAMPLE")))
  m <- e$records[[1]]
  stopifnot(inherits(m, "SqsMessage"), m$body == "caf\u00e9", is.null(e$records[[2]]$body),
            identical(m$message_attributes$probe$binary_value, as.raw(c(0,255))),
            inherits(try(SqsEvent$parse(charToRaw("{}")), silent=TRUE), "try-error"))'
perl -Idist/objects -MSqs -e '
  my $m = Sqs::SqsEvent->parse($ENV{SAMPLE})->{records}[0];
  die unless ref($m) eq "Sqs::SqsMessage" && $m->{body} eq "caf\x{e9}";
  die unless $m->{message_attributes}{probe}{binary_value} eq "\0\xff";
  eval { Sqs::SqsEvent->parse("{}") }; die unless $@;'
julia --startup-file=no -e '
  include("dist/objects/Sqs.jl")
  e = parse(Sqs.SqsEvent, ENV["SAMPLE"])
  m = first(e.records)
  @assert m.body == "café" && isnothing(last(e.records).body)
  @assert m.message_attributes["probe"].binary_value == UInt8[0,255]
  try parse(Sqs.SqsEvent, "{}"); error("expected error"); catch err; @assert err isa ArgumentError; end'
"$NODE" events/objects/tests/node.cjs
PYTHONPATH=dist/objects:events "$PYTHON" events/objects/tests/python.py
echo 'PASS native SQS payloads on all 13 foreign hosts'
