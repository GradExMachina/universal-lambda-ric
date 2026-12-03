#!/bin/sh
set -eu
make ffi json
cargo build --locked --release -p fadews-json --example replay
g++ -std=c++17 -O3 -Wall -Wextra -Werror -Iinclude -Idist/include -Ijson/generated json/bench/all/main.cpp -Ldist -lfadews_ric_ffi -Wl,-rpath,'$ORIGIN' -o dist/cpp-replay
mkdir -p dist/goreplay/model
cp json/generated/model.go dist/goreplay/model/
cp json/bench/all/main.go dist/goreplay/
cat >dist/goreplay/go.mod <<'MODULE'
module bench.local/replay
go 1.21
require fadews.local/ric v0.0.0
replace fadews.local/ric => ../../bindings/go
MODULE
(cd dist/goreplay && go build -buildvcs=false -o ../go-replay && go vet -buildvcs=false ./...)
"${DOTNET:-dotnet}" build json/bench/all/Replay.csproj -c Release -o dist/csharp-replay --disable-build-servers
cp dist/libfadews_ric_ffi.so dist/csharp-replay/
