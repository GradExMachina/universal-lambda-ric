# Node.js 24 client for Lambda container images

Keep your handler, dependencies and `CMD ["index.handler"]`. In an AWS Node.js 24 image the default installation replaces `/var/runtime/rapid-client.node` and adds license notices. AWS's JavaScript bootstrap, entrypoint, SDK, context and response stream writer stay in place. No handler imports or runtime configuration changes are required.

## Add the client to an existing image

From the repository root, build a local client for the architecture of your Lambda function. Use `linux/arm64` or `linux/amd64` throughout. The examples use the Buildx Docker driver, which can resolve local image tags. A remote builder needs access to the build artifact.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/node/Dockerfile --target client -t universal-ric-client:local .
```

Add the `RUN` line to your application Dockerfile after the runtime is installed and before switching to an unprivileged user.

```dockerfile
FROM public.ecr.aws/lambda/nodejs:24
RUN --mount=from=universal-ric-client:local,target=/ric node /ric/install.cjs /var/runtime
COPY index.mjs /var/task/
CMD ["index.handler"]
```

If your image already installs the npm RIC, pass the directory containing its `index.mjs`, such as `/var/task/node_modules/aws-lambda-ric`, in place of `/var/runtime`. Keep your existing entrypoint. The installer checks the expected bootstrap call sites and loads the addon in the target environment at build time. An unfamiliar bundle or incompatible shared library fails the build. Pin the base by digest for repeatable builds.

## Build a reusable parent image

To change only your application's `FROM` line, build the AWS parent locally.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/node/Dockerfile -t universal-ric-node:24 .
```

Use `FROM universal-ric-node:24` in your Dockerfile. For a pinned AWS image, pass `--build-arg AWS_BASE=public.ecr.aws/lambda/nodejs@sha256:…` to the parent build. Build the final image from your application directory with the same platform and `--provenance=false`. See [AWS's Node.js container instructions](https://docs.aws.amazon.com/lambda/latest/dg/nodejs-image.html) for deployment.

For an image without a RIC, use the Debian parent. It includes the checksum-verified JavaScript bundle from `aws-lambda-ric@4.0.2`, the Rust addon and an entrypoint. The build skips npm's C++ build scripts. Install your application's dependencies, including any SDK packages it uses.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/node/Dockerfile --target node -t universal-ric-node:24-bookworm .
```

Use `FROM universal-ric-node:24-bookworm`, or copy the client into a compatible glibc-based Node 24 image.

```dockerfile
FROM node:24-bookworm-slim
COPY --from=universal-ric-node:24-bookworm /opt/universal-ric /opt/universal-ric
WORKDIR /var/task
COPY index.mjs ./
ENTRYPOINT ["/opt/universal-ric/entrypoint"]
CMD ["index.handler"]
```

The AWS bootstrap we tested passes the optional invocation ID to buffered replies and errors. The npm 4.0.2 bootstrap omits it. The addon forwards it when supplied. Both bootstraps keep their own handler and streaming semantics. The Debian parent expects a Runtime API endpoint. Only the AWS parent bundles the local emulator.

## Optional decoding and restore hooks

The installer accepts two optional arguments after the RIC directory. For parent builds use the corresponding build arguments.

| Build argument | Default | Opt-in behavior |
|---|---|---|
| `JSON_MODE` | `legacy` | `receiveJson` decodes JSON into JavaScript values with the Rust visitor. |
| `SNAPSTART_HOOKS` | `0` | `1` runs application hooks after handler loading and before polling. |

For example, to enable direct decoding in an existing AWS image, use

```dockerfile
RUN --mount=from=universal-ric-client:local,target=/ric node /ric/install.cjs /var/runtime receiveJson
```

The parent build equivalent is `--build-arg JSON_MODE=receiveJson`. Both modes construct the usual Lambda context. Direct decoding skips event-model validation and the intermediate JavaScript JSON string. It falls back to V8 for unsupported media types or inputs the visitor rejects. Payload shape matters. [Arrays of small objects](../../json/README.md#local-measurements) can be slower with the visitor. The default uses V8's `JSON.parse` throughout.

Either opt-in edits specific sites in the upstream JavaScript at build time. With both defaults the bootstrap stays byte-for-byte unchanged. Re-run the tests after an upstream update.

### SnapStart

Use `--build-arg SNAPSTART_HOOKS=1` or append `1` after the installer's JSON mode. Package a `lambda-snapstart.mjs` file under the task root. For example, an application that caches an instance identifier could export

```js
import { randomBytes } from "node:crypto";

export let instanceId = randomBytes(16).toString("hex");

export function beforeSnapshot() {
  instanceId = undefined;
}

export function afterRestore(seed) {
  instanceId = seed.subarray(0, 16).toString("hex");
}
```

Your handler can import the live `instanceId` binding. Both hooks may be async. The helper awaits the restore response, then reads 32 fresh bytes from the OS for application-owned state. A hook failure reports the phase error and stops the runtime. Ordinary initialization skips the hooks. The integration requires a single worker. Enabling the hooks does not enable SnapStart on a function or automatically refresh other cached state. Review the [AWS container hook contract](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-runtime-hooks-custom.html) and [uniqueness requirements](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-uniqueness.html).

## Local verification

```sh
./docker/node/test.sh
SNAPSTART_HOOKS=1 ./docker/node/test.sh
PLATFORM=linux/amd64 ./docker/node/test.sh
```

The tests run both parents and both decoders as a non-root user on a read-only filesystem. They exercise ESM and CommonJS handlers, context, invocation IDs, warm reuse, init and handler errors, a 5.5 MiB string and an 8 MiB stream whose first chunk must arrive before the handler sends the rest. The AWS tests also invoke the image's normal entrypoint and `CMD` through the bundled emulator. The hook tests simulate two restores and check for distinct seeds. Cross-architecture builds use a native Rust compiler and require emulation or a matching builder to run target Node binaries.

## Durable replay in Docker

A local Linux ARM64 run compared the stock AWS Node.js 24.22.3 image with both Rust modes using the same AWS bootstrap and [handler](bench.js). The nine [simulator events](../../results/all/fixtures/) total 26,002,281 bytes. The last contains 5.5 MiB of step results. The handler reads the request ID from the Lambda context and sums the result lengths and operation count. The mock checks every reply.

| AWS Node 24 image | Nine events, ms | Final event, ms | Peak RSS, MiB |
|---|---:|---:|---:|
| stock | 164.22 | 32.80 | 144.8 |
| legacy | 84.73 | 18.90 | 101.5 |
| receiveJson | 51.18 | 9.56 | 99.6 |

Each mode ran in 12 fresh containers in balanced order. Each process replayed seven sequences, with the first two excluded from timing. The nine-event column is the median of 60 sums of elapsed times from sending each event to receiving its reply. The final-event column takes the median for the largest event alone. Peak RSS is the median Linux high-water mark of the whole handler process through all seven sequences. It excludes the separate mock server.

These measurements include AWS context construction, a small handler and buffered response serialization. They exclude cold starts, idle time between requests, the durable SDK, restore and Lambda service overhead. They do not predict production performance.

To reproduce the run with Docker and Python 3, use the same base digest and run on native ARM64. Omit `--base` to try the latest Node 24 image on the Docker host's architecture.

```sh
python3 docker/node/bench.py \
  --base public.ecr.aws/lambda/nodejs@sha256:9b4231880fa61eb8480dcc6f781600d492f31273ac827e3c61ed9b694c0bb9bf \
  > docker-node.jsonl
python3 docker/node/bench.py --report < docker-node.jsonl
```

To check the [saved measurements](../../results/docker-node.jsonl) without Docker, run `python3 docker/node/bench.py --report < results/docker-node.jsonl`.
