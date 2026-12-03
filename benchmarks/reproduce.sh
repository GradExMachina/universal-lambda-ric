#!/usr/bin/env bash
# Build the selected pairs and run the checked local durable-event replay.
set -euo pipefail
cd "$(dirname "$0")/.."
py=${PYTHON:-python3}
export DOTNET=${DOTNET:-dotnet} GOTOOLCHAIN=${GOTOOLCHAIN:-go1.26.11}
export DART_LEGACY=${DART_LEGACY:-dart}
out=${OUT:-dist/comparison}
up="$PWD/dist/up"
if [[ $* == *--help* ]]; then
    exec "$py" benchmarks/compare/run.py --help
fi
mkdir -p "$up" "$out" dist/include/nlohmann
wanted=" $* "
want() { [[ $wanted != *" --only "* || $wanted == *" $1 "* ]]; }
fetch() {
    local url=$1 file=$2 digest=$3
    if [[ ! -f $file ]]; then
        curl -fsSL --retry 3 "$url" > "$file.part"
        mv "$file.part" "$file"
    fi
    echo "$digest  $file" | sha256sum --check
}
checkout() {
    local dir="$up/${1##*/}"
    if [[ ! -d $dir ]]; then
        git init -q --object-format=sha1 "$dir"
        git -C "$dir" fetch --depth 1 "https://github.com/$1.git" "$2"
        git -C "$dir" checkout -q --detach FETCH_HEAD
    fi
    test "$(git -C "$dir" rev-parse HEAD)" = "$2"
}
export CPP_NODE_CLIENT=${CPP_NODE_CLIENT:-$up/aws-lambda-nodejs-runtime-interface-client/rapid-client.node}
export CPP_PYTHON_DIR=${CPP_PYTHON_DIR:-$up/python}
export R_LIBS="$up/R:${R_LIBS:-}"
export PERL5LIB="$up/AWS-Lambda-0.11.0/lib:${PERL5LIB:-}"
if want Ruby; then export GEM_PATH="$up/gems:$(gem env gempath)"; fi
build() {
    make ffi
    if want Python; then
        make json
        "$py" -c 'import simplejson'
        if ! compgen -G "$CPP_PYTHON_DIR/runtime_client*.so" >/dev/null; then
            checkout aws/aws-lambda-python-runtime-interface-client cd70edc8eea0d6f720ba3fe330d191935f288132
            "$py" -m pip install --no-deps --target "$CPP_PYTHON_DIR" "$up/aws-lambda-python-runtime-interface-client"
        fi
    fi
    if want Node; then
        if ! want Python; then
            cargo build --locked --release --target-dir target/json -p fadews-ric-node --features json
            mkdir -p dist/json
            cp target/json/release/libfadews_ric_node.so dist/json/rapid-client.node
        fi
        if [[ ! -f $CPP_NODE_CLIENT ]]; then
            checkout aws/aws-lambda-nodejs-runtime-interface-client e0ce832beceb697d2aba7a3783bb596c48154208
            (cd "$up/aws-lambda-nodejs-runtime-interface-client" && RIC_NATIVE_CLIENT=cpp npm ci --omit=dev --no-audit --no-fund)
        fi
    fi
    if want Rust; then
        cargo build --locked --release -p fadews-json --example replay
        cargo build --locked --release --manifest-path benchmarks/compare/rust/Cargo.toml --target-dir target/up
    fi
    if want C++; then
        fetch https://raw.githubusercontent.com/nlohmann/json/v3.11.3/single_include/nlohmann/json.hpp dist/include/nlohmann/json.hpp 9bea4c8066ef4a1c206b2be5a36302f8926f7fdc6087af5d20b417d0cf103ea6
        fetch https://codeload.github.com/awslabs/aws-lambda-cpp/tar.gz/refs/tags/v1.0.1 "$up/cpp.tgz" 9b1286f71f0c6c8239254fd81c3a1b96b5dd29a34d10d993493bbdae5ca92a35
        tar xf "$up/cpp.tgz" -C "$up"
        cmake -S "$up/aws-lambda-cpp-1.0.1" -B "$up/cpp-build" -DCMAKE_BUILD_TYPE=Release
        cmake --build "$up/cpp-build" -j 4
        cxx=(g++ -std=c++17 -O3 -Idist/include -Ijson/generated json/bench/all/main.cpp)
        "${cxx[@]}" -Iinclude -Ldist -lfadews_ric_ffi -Wl,-rpath,'$ORIGIN' -o dist/cpp-replay
        "${cxx[@]}" -DUPSTREAM -I"$up/aws-lambda-cpp-1.0.1/include" ${CURL_CFLAGS:-} "$up/cpp-build/libaws-lambda-runtime.a" ${CURL_LIBS:--lcurl} -o "$up/cpp"
    fi
    if want Go; then
        mkdir -p dist/goreplay/model
        cp json/generated/model.go dist/goreplay/model/
        cp json/bench/all/main.go dist/goreplay/
        printf '%s\n' 'module bench.local/replay' 'go 1.21' 'require fadews.local/ric v0.0.0' 'replace fadews.local/ric => ../../bindings/go' >dist/goreplay/go.mod
        (cd dist/goreplay && go build -buildvcs=false -o ../go-replay .)
        (cd benchmarks/compare/go && go build -mod=readonly -buildvcs=false -tags lambda.norpc -o "$up/go" .)
    fi
    if want .NET; then
        "$DOTNET" build json/bench/all/Replay.csproj -c Release -o dist/csharp-replay --disable-build-servers
        cp dist/libfadews_ric_ffi.so dist/csharp-replay/
        "$DOTNET" build benchmarks/compare/dotnet/Upstream.csproj -c Release -o "$up/dotnet" --disable-build-servers -p:RestoreSources=https://api.nuget.org/v3/index.json -p:RestoreLockedMode=true
    fi
    if want Ruby; then
        gem list -i --exact aws_lambda_ric -v 3.2.1 || gem install --install-dir "$up/gems" aws_lambda_ric -v 3.2.1 --no-document
    fi
    if want Swift; then
        make swift
        swift build --package-path benchmarks/compare/swift --scratch-path "$up/swift" -c release -j 4 --disable-automatic-resolution
    fi
    if want PowerShell; then
        checkout awslabs/aws-lambda-powershell-runtime 55c81159a55712c5984a84cfc26ae051ad1e28e2
        make dotnet
    fi
    if want Dart; then
        checkout awslabs/aws-lambda-dart-runtime bf47059d53b74bc6f227aafc29872ba16703f3eb
        make dart DART="$DART_LEGACY"
        sh benchmarks/compare/build_dart.sh
    fi
    if want R; then
        make r
        if ! Rscript --vanilla -e 'stopifnot(packageVersion("lambdr")=="1.2.5")'; then
            mkdir -p "$up/R"
            fetch https://cran.r-project.org/src/contrib/lambdr_1.2.5.tar.gz "$up/r.tgz" 84fafa1c41fea4f3984a48117e4d7b80efd87d5aa0199558a545245582ef6aed
            R CMD INSTALL --library="$up/R" "$up/r.tgz"
        fi
    fi
    if want Perl; then
        fetch https://cpan.metacpan.org/authors/id/S/SH/SHOGO/AWS-Lambda-0.11.0.tar.gz "$up/perl.tgz" 585c7118940be5c8027a5d5b27446041379a1023f119beb7b9d198dee82d23a0
        tar xf "$up/perl.tgz" -C "$up"
    fi
    if want Julia; then julia --startup-file=no --project=bindings/julia -e 'using Pkg; Pkg.instantiate()'; fi
    if want Zig; then zig build-exe -O ReleaseFast -femit-bin=dist/zig-bootstrap experiments/zig/bootstrap.zig; fi
}
if [[ ${SKIP_BUILD:-0} != 1 ]]; then build; fi
pin=()
if [[ -n ${SERVER_CPU:-} ]]; then pin=(taskset -c "$SERVER_CPU"); fi
"${pin[@]}" "$py" benchmarks/compare/run.py "$@" > "$out/samples.jsonl.tmp"
"$py" benchmarks/compare/report.py "$out/samples.jsonl.tmp" > "$out/summary.csv.tmp"
mv "$out/samples.jsonl.tmp" "$out/samples.jsonl"
mv "$out/summary.csv.tmp" "$out/summary.csv"
cat "$out/summary.csv"
