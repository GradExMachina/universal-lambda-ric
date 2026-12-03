# Build with the repository root as the context and one Linux target platform.
ARG PYTHON_BASE=public.ecr.aws/lambda/python:3.13
ARG RUBY_BASE=public.ecr.aws/lambda/ruby:3.4
# Compiled targets take application sources from --build-context app=DIR.
FROM debian:bookworm-slim AS app
RUN echo 'Supply application sources with --build-context app=DIR' >&2 && exit 1

FROM rust:1.100.1-slim-bookworm AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src/ src/
COPY bindings/allocator.rs bindings/
COPY bindings/node/ bindings/node/
COPY bindings/ffi/ bindings/ffi/
COPY json/Cargo.toml json/
COPY json/src/ json/src/
COPY json/derive/ json/derive/
RUN cargo build --locked --release -p fadews-ric-ffi

FROM build AS python-build
RUN apt-get update && apt-get install -y --no-install-recommends python3-dev
COPY bindings/python/ bindings/python/
COPY include/ include/
RUN cc -std=gnu11 -fPIC -shared -O3 -Wl,--exclude-libs,ALL -Wl,--gc-sections \
    -Iinclude $(python3-config --includes) bindings/python/module.c \
    target/release/libfadews_ric_ffi.a -o /runtime_client.abi3.so

FROM scratch AS transport
COPY --from=build /src/target/release/libfadews_ric_ffi.so /dist/
COPY LICENSE-APACHE NOTICE THIRD-PARTY-LICENSES /licenses/

FROM scratch AS python-client
COPY --from=python-build /runtime_client.abi3.so /
COPY --from=transport /licenses /licenses
COPY docker/python/install.py /

FROM ${PYTHON_BASE} AS python
RUN --mount=from=python-client,target=/ric python /ric/install.py

FROM ${RUBY_BASE} AS ruby
COPY --from=transport / /opt/ric/
COPY bindings/ruby/ric.rb /opt/ric/bindings/ruby/
COPY docker/ruby/rapid.rb /opt/ric/
RUN GEM_PATH=/var/runtime ruby -e 'spec = Gem::Specification.find_by_name("aws_lambda_ric", "= 3.2.1"); \
    File.open(File.join(spec.full_gem_path,"lib/aws_lambda_ric/lambda_server.rb"),"a") { |f| f.puts "\nrequire \"/opt/ric/rapid.rb\"" }; \
    require "aws_lambda_ric/lambda_server"; abort unless RapidClient.ancestors.first == UniversalRapid'

FROM debian:bookworm-slim AS perl
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl perl libffi-platypus-perl libjson-xs-perl libtry-tiny-perl && \
    rm -rf /var/lib/apt/lists/* && \
    curl -fsSL https://cpan.metacpan.org/authors/id/S/SH/SHOGO/AWS-Lambda-0.11.0.tar.gz -o /tmp/p && \
    echo '585c7118940be5c8027a5d5b27446041379a1023f119beb7b9d198dee82d23a0  /tmp/p' | sha256sum -c - && \
    tar -xf /tmp/p -C /opt && rm /tmp/p
COPY --from=transport / /opt/ric/
COPY bindings/perl/UniversalRIC.pm /opt/ric/bindings/perl/
COPY docker/perl/start.pl /opt/ric/
WORKDIR /var/task
ENTRYPOINT ["perl","-I/opt/AWS-Lambda-0.11.0/lib","-I/opt/ric/bindings/perl","/opt/ric/start.pl"]

FROM debian:bookworm-slim AS r-base
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl \
    r-base-core r-cran-httr r-cran-logger r-cran-jsonlite && rm -rf /var/lib/apt/lists/* && \
    curl -fsSL https://cran.r-project.org/src/contrib/lambdr_1.2.5.tar.gz -o /tmp/r.tar.gz && \
    echo '84fafa1c41fea4f3984a48117e4d7b80efd87d5aa0199558a545245582ef6aed  /tmp/r.tar.gz' | sha256sum -c - && \
    R CMD INSTALL /tmp/r.tar.gz && rm /tmp/r.tar.gz

FROM build AS r-build
COPY --from=r-base /usr/share/R/include /rinclude
COPY include/ include/
COPY bindings/r/ric.c .
RUN cc -shared -fPIC -O3 -Wl,--exclude-libs,ALL -Iinclude -I/rinclude ric.c \
    target/release/libfadews_ric_ffi.a -o /ric_r.so

FROM r-base AS r
COPY --from=r-build /ric_r.so /opt/ric/
COPY --from=transport /licenses /opt/ric/licenses
COPY bindings/r/ric.R docker/r/start.R /opt/ric/
WORKDIR /var/task
ENTRYPOINT ["Rscript","/opt/ric/start.R"]

FROM julia:1.11-bookworm AS julia
COPY bindings/julia/ /opt/ric/bindings/julia/
ENV JULIA_DEPOT_PATH=/opt/depot: JULIA_LOAD_PATH=@:/opt/ric/bindings/julia:@stdlib
RUN julia --project=/opt/ric/bindings/julia -e 'using Pkg; Pkg.instantiate(); using JSON'
ENV JULIA_DEPOT_PATH=/tmp/julia:/opt/depot:
COPY --from=transport / /opt/ric/
COPY docker/julia/start.jl /opt/ric/
WORKDIR /var/task
ENTRYPOINT ["julia","--project=.","/opt/ric/start.jl"]

FROM mcr.microsoft.com/dotnet/sdk:10.0 AS dotnet-build
WORKDIR /src
COPY bindings/dotnet bindings/dotnet
RUN dotnet publish bindings/dotnet -c Release -o /ric

FROM dotnet-build AS powershell-build
RUN dotnet tool install PowerShell --version 7.6.1 --tool-path /opt/ps
RUN git init /aws && cd /aws && git fetch --depth 1 \
    https://github.com/awslabs/aws-lambda-powershell-runtime.git 55c81159a55712c5984a84cfc26ae051ad1e28e2 && \
    git checkout FETCH_HEAD

FROM mcr.microsoft.com/dotnet/runtime:10.0 AS powershell
COPY --from=transport / /opt/ric/
COPY --from=dotnet-build /ric/Fadews.Ric.dll /opt/ric/dist/
COPY --from=powershell-build /opt/ps /opt/ps
COPY --from=powershell-build /aws/powershell-runtime/source/ /opt/ric/aws/
COPY --from=powershell-build /aws/LICENSE /aws/NOTICE /opt/ric/aws/
COPY docker/powershell/start.ps1 /opt/ric/
WORKDIR /var/task
ENTRYPOINT ["/opt/ps/pwsh","-NoProfile","-NonInteractive","-File","/opt/ric/start.ps1"]

FROM dotnet-build AS dotnet-app
COPY --from=app / docker/dotnet/
COPY docker/dotnet/RuntimeTransport.cs docker/dotnet/
RUN dotnet publish docker/dotnet -c Release -o /app

FROM mcr.microsoft.com/dotnet/runtime:10.0 AS dotnet
WORKDIR /var/task
COPY --from=dotnet-app /app/ ./
COPY --from=transport /dist/ ./
COPY --from=transport /licenses /opt/ric/licenses
ENTRYPOINT ["dotnet"]
CMD ["App.dll"]

FROM swift:6.2.3-noble AS swift-build
WORKDIR /src
COPY bindings/swift/ bindings/swift/
COPY include/ include/
COPY --from=transport /dist/ /usr/lib/
COPY --from=app / app/
COPY docker/swift/Sources/App/Run.swift app/Sources/App/
COPY bindings/swift/RIC.swift app/Sources/App/
WORKDIR /src/app
RUN --mount=type=cache,target=/src/app/.build,sharing=locked swift build --disable-automatic-resolution -c release -j 4 \
      -Xswiftc -I -Xswiftc /src/bindings/swift && cp .build/release/App /handler

FROM swift:6.2.3-noble-slim AS swift
COPY --from=transport /dist/ /usr/lib/
COPY --from=transport /licenses /opt/ric/licenses
COPY --from=swift-build /handler /app
ENTRYPOINT ["/app"]

FROM golang:1.26-bookworm AS go-build
WORKDIR /ric
COPY include include
COPY bindings/go bindings/go
COPY --from=build /src/target/release/libfadews_ric_ffi.a target/release/
COPY docker/go/install.sh docker/go/transport.go.in ./
WORKDIR /app
COPY --from=app / ./
RUN sh /ric/install.sh && CGO_ENABLED=1 go build -tags lambda.norpc -o /handler .

FROM debian:bookworm-slim AS go
COPY --from=go-build /handler /
COPY --from=go-build /ric/aws/LICENSE* /opt/aws/
COPY --from=transport /licenses /opt/ric/licenses
ENTRYPOINT ["/handler"]

FROM build AS rust-app
COPY docker/rust/Cargo.toml docker/rust/lib.rs docker/rust/
COPY --from=app / docker/rust/example/
WORKDIR /src/docker/rust/example
ARG RUST_BIN=app
RUN cargo build --locked --release --bin "$RUST_BIN" --manifest-path Cargo.toml && cp target/release/"$RUST_BIN" /handler

FROM debian:bookworm-slim AS rust
COPY --from=transport /licenses /opt/ric/licenses
COPY --from=rust-app /handler /app
ENTRYPOINT ["/app"]

FROM dart:2.19.6 AS dart-app
WORKDIR /app
COPY --from=app / ./
COPY docker/dart/run.dart .
COPY bindings/dart/ric.dart .
RUN dart pub get && dart compile exe --no-sound-null-safety main.dart -o /handler

FROM debian:bookworm-slim AS dart
COPY --from=transport / /opt/ric/
ENV RIC_LIBRARY=/opt/ric/dist/libfadews_ric_ffi.so _HANDLER=handler
COPY --from=dart-app /handler /
ENTRYPOINT ["/handler"]

FROM build AS cpp-build
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl g++ nlohmann-json3-dev libcurl4-openssl-dev && \
    curl -fsSL https://codeload.github.com/awslabs/aws-lambda-cpp/tar.gz/refs/tags/v1.0.1 -o /tmp/c && \
    echo '9b1286f71f0c6c8239254fd81c3a1b96b5dd29a34d10d993493bbdae5ca92a35  /tmp/c' | sha256sum -c - && \
    tar -xf /tmp/c
COPY include include
COPY --from=app / cpp/
COPY docker/cpp/run.hpp cpp/
# Link the upstream response factories. Discard its unused HTTP client.
RUN g++ -std=c++17 -O3 -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -Iinclude -Iaws-lambda-cpp-1.0.1/include cpp/main.cpp \
    aws-lambda-cpp-1.0.1/src/runtime.cpp target/release/libfadews_ric_ffi.a -o /app

FROM debian:bookworm-slim AS cpp
COPY --from=transport /licenses /opt/ric/licenses
COPY --from=cpp-build /src/aws-lambda-cpp-1.0.1/LICENSE /src/aws-lambda-cpp-1.0.1/NOTICE /opt/aws/
COPY --from=cpp-build /app /
ENTRYPOINT ["/app"]

FROM python:3.12-slim-bookworm AS zig-build
RUN pip install --no-cache-dir ziglang==0.13.0
WORKDIR /src
COPY --from=app / ./
COPY experiments/zig/bootstrap.zig ./
RUN python -m ziglang build-exe main.zig -O ReleaseSafe -mcpu baseline -femit-bin=/app

FROM scratch AS zig
COPY LICENSE-APACHE NOTICE /licenses/
COPY --from=zig-build /app /
ENTRYPOINT ["/app"]

# Building without a --target produces just the shared transport.
FROM transport AS client
