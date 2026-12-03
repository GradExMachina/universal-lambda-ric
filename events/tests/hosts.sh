#!/usr/bin/env bash
# Test the opt-in ABI against the same three outcomes from each language.
set -euo pipefail
out=dist/host-checks
mkdir -p "$out"
export LD_LIBRARY_PATH="$PWD/dist/events:${LD_LIBRARY_PATH:-}"
export OK='{"Records":[]}'
export MODEL='sqs::SqsEvent'

cat >"$out/main.cpp" <<'EOF'
#include "ric_events.h"
#include <cassert>
#include <string_view>
int main() {
    auto check = [](std::string_view m, std::string_view b) {
        return ric_event_check(m.data(), m.size(), b.data(), b.size());
    };
    assert(!check("sqs::SqsEvent", R"({"Records":[]})"));
    assert(check("sqs::SqsEvent", "{}") == 2);
    assert(check("missing","{}") == 1);
}
EOF
g++ -std=c++17 -Iinclude "$out/main.cpp" -Ldist/events -luniversal_ric_events -o "$out/cpp"
"$out/cpp"
(cd bindings/go && go test -buildvcs=false -tags ric_events .)

ruby -r ./events/hosts/events.rb -e '
  raise unless AwsEvents.check(ENV.fetch("MODEL"), ENV.fetch("OK")) == 0
  raise unless AwsEvents.check(ENV.fetch("MODEL"), "{}") == 2
  raise unless AwsEvents.check("missing", "{}") == 1'
Rscript --vanilla -e '
  source("events/hosts/events.R")
  stopifnot(check_event(Sys.getenv("MODEL"),charToRaw(Sys.getenv("OK"))) == 0,
            check_event(Sys.getenv("MODEL"),charToRaw("{}")) == 2,
            check_event("missing",charToRaw("{}")) == 1)'
perl -Ievents/hosts -MAwsEvents -e '
  die unless AwsEvents::check($ENV{MODEL},$ENV{OK}) == 0;
  die unless AwsEvents::check($ENV{MODEL},"{}") == 2;
  die unless AwsEvents::check("missing","{}") == 1;'
julia --startup-file=no -e '
  include("events/hosts/Events.jl")
  @assert AwsEvents.check(ENV["MODEL"],ENV["OK"]) == 0
  @assert AwsEvents.check(ENV["MODEL"],"{}") == 2
  @assert AwsEvents.check("missing","{}") == 1'
cat >"$out/main.swift" <<'EOF'
import Foundation
let env = ProcessInfo.processInfo.environment
let model = env["MODEL"]!
precondition(checkEvent(model, Data(env["OK"]!.utf8)) == 0)
precondition(checkEvent(model, Data("{}".utf8)) == 2)
precondition(checkEvent("missing", Data("{}".utf8)) == 1)
EOF
swiftc -import-objc-header include/ric_events.h -Ldist/events -luniversal_ric_events \
    events/hosts/Events.swift "$out/main.swift" -o "$out/swift"
"$out/swift"

cat >"$out/main.dart" <<'EOF'
import 'dart:typed_data';
import 'dart:io';
import '../../bindings/dart/events.dart';

void main() {
  final model = Platform.environment['MODEL']!;
  int check(String name, String data) => checkEvent(name, Uint8List.fromList(data.codeUnits));
  if (check(model, Platform.environment['OK']!) != 0 ||
      check(model, '{}') != 2 || check('missing','{}') != 1) throw StateError('event check');
}
EOF
(cd bindings/dart && "$DART" pub get)
"$DART" --packages=bindings/dart/.dart_tool/package_config.json "$out/main.dart"

cat >"$out/Test.csproj" <<'EOF'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0</TargetFramework><OutputType>Exe</OutputType></PropertyGroup>
  <ItemGroup><Compile Include="../../events/hosts/Events.cs" /></ItemGroup>
</Project>
EOF
cat >"$out/Test.cs" <<'EOF'
using Fadews;
const string model = "sqs::SqsEvent";
return AwsEvents.Check(model, "{\"Records\":[]}"u8.ToArray()) == 0
    && AwsEvents.Check(model, "{}"u8.ToArray()) == 2
    && AwsEvents.Check("missing", "{}"u8.ToArray()) == 1 ? 0 : 1;
EOF
"$DOTNET" run --project "$out/Test.csproj" -c Release
pwsh -NoProfile -NonInteractive -Command '
  $ErrorActionPreference = "Stop"
  Add-Type -Path events/hosts/Events.cs
  $bytes = [Text.Encoding]::UTF8
  if ([Fadews.AwsEvents]::Check($env:MODEL, $bytes.GetBytes($env:OK)) -ne 0 -or
      [Fadews.AwsEvents]::Check($env:MODEL, $bytes.GetBytes("{}")) -ne 2 -or
      [Fadews.AwsEvents]::Check("missing", $bytes.GetBytes("{}")) -ne 1) { throw "event check" }'
cat >"$out/check.zig" <<'EOF'
const check = @import("events").check;
const expect = @import("std").testing.expect;
test "SQS" {
    try expect(check("sqs::SqsEvent", "{\"Records\":[]}") == 0);
    try expect(check("sqs::SqsEvent", "{}") == 2);
    try expect(check("missing", "{}") == 1);
}
EOF
zig test -lc -Ldist/events -luniversal_ric_events --dep events -Mroot="$out/check.zig" -Mevents=events/hosts/events.zig
echo 'PASS C++, Go, Ruby, R, Perl, Julia, Swift, Dart, C#, PowerShell and Zig event checks'
