#!/bin/sh
set -eu
make -j2 rust python node
g++ -std=c++17 -Wall -Wextra -Werror -O3 -Iinclude benchmarks/seven/cpp.cpp -Ldist -lfadews_ric_ffi -Wl,-rpath,'$ORIGIN' -o dist/cpp-bench
(cd bindings/go && go build -buildvcs=false -o ../../dist/go-bench ./bench)
"${DOTNET:-dotnet}" build benchmarks/seven/dotnet/Bench.csproj -c Release -o dist/bench --disable-build-servers
cp dist/libfadews_ric_ffi.so dist/bench/
