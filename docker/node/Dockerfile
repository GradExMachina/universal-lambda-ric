# Build for the target Linux architecture. The build toolchain stays out of
# the application image. Run from the repository root with Docker BuildKit.
ARG AWS_BASE=public.ecr.aws/lambda/nodejs:24
FROM --platform=$BUILDPLATFORM rust:1.100.1-slim-bookworm AS build
ARG BUILDARCH
ARG TARGETARCH
RUN case "$TARGETARCH" in \
      amd64) arch=x86_64; pkg=x86-64 ;; \
      arm64) arch=aarch64; pkg=aarch64 ;; \
      *) echo "Unsupported Lambda architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac && \
    if [ "$BUILDARCH" != "$TARGETARCH" ]; then \
      apt-get update && apt-get install -y --no-install-recommends \
        gcc-$pkg-linux-gnu libc6-dev-$TARGETARCH-cross && \
      rustup target add "$arch-unknown-linux-gnu"; \
    fi && echo "$arch-unknown-linux-gnu" >/tmp/target
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src/ src/
COPY bindings/allocator.rs bindings/
COPY bindings/node/ bindings/node/
COPY bindings/ffi/ bindings/ffi/
COPY json/Cargo.toml json/
COPY json/src/ json/src/
COPY json/derive/ json/derive/
ENV CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x86_64-linux-gnu-gcc \
    CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
RUN target=$(cat /tmp/target) && \
    cargo build --locked --target "$target" --release -p fadews-ric-node --features json && \
    cp target/"$target"/release/libfadews_ric_node.so /rapid-client.node

# Optional portable build artifact for an image with its own RIC installed.
FROM scratch AS client
COPY --from=build /rapid-client.node /rapid-client.node
COPY docker/node/install.cjs /install.cjs
COPY bindings/node/snapstart.cjs /snapstart.cjs
COPY LICENSE-APACHE NOTICE THIRD-PARTY-LICENSES /licenses/
COPY json/THIRD-PARTY-LICENSES /licenses/JSON-THIRD-PARTY-LICENSES

# Keep the AWS entrypoint, bootstrap, SDK, and emulator in the base image.
FROM ${AWS_BASE} AS aws
ARG JSON_MODE=legacy
ARG SNAPSTART_HOOKS=0
RUN --mount=from=client,target=/ric node /ric/install.cjs /var/runtime "$JSON_MODE" "$SNAPSTART_HOOKS"

# Applications with a non-AWS Node image can copy /opt/universal-ric.
# The published index.mjs bundles the JS dependencies. Never run npm's
# C++/curl build scripts or copy native build dependencies into the image.
FROM --platform=$BUILDPLATFORM node:24-bookworm-slim AS npm-build
WORKDIR /tmp
RUN npm pack --ignore-scripts --silent aws-lambda-ric@4.0.2 && \
    echo "144e55b24c7b998367a809d65895d43ac2e9d951a076c26c0a844b1536bc2f8624d1056d02ba91f2ae7cc8f03ef900b56bbdd95895c1436007df59c802fecd39  aws-lambda-ric-4.0.2.tgz" | sha512sum -c - && \
    tar -xf aws-lambda-ric-4.0.2.tgz package/index.mjs package/LICENSE package/NOTICE package/THIRD-PARTY-LICENSES
FROM node:24-bookworm-slim AS node
ARG JSON_MODE=legacy
ARG SNAPSTART_HOOKS=0
RUN --mount=from=npm-build,source=/tmp/package,target=/pkg --mount=from=client,target=/ric \
    cp -r /pkg /opt/universal-ric && \
    node /ric/install.cjs /opt/universal-ric "$JSON_MODE" "$SNAPSTART_HOOKS"
COPY --chmod=755 docker/node/entrypoint.sh /opt/universal-ric/entrypoint
WORKDIR /var/task
ENTRYPOINT ["/opt/universal-ric/entrypoint"]

FROM aws AS aws-test
COPY docker/node/tests/ /var/task/
CMD ["index.handler"]

FROM node AS node-test
COPY docker/node/tests/ /var/task/
CMD ["index.handler"]

# Default target contains the client, without a sample handler.
FROM aws AS runtime
