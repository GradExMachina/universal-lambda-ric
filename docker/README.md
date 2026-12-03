# Keep your Lambda handler in a container

Choose the row that matches your handler's calling convention. The script parents load application code at startup. The compiled targets build your executable from source. You can keep the handler body and signature in both cases. Some targets require a new startup call. Julia and Zig have project-specific conventions because this experiment has no upstream handler API for those two languages.

The targets connect directly to `AWS_LAMBDA_RUNTIME_API`. Thirteen use the shared Rust client. Zig uses its own implementation. These are local build recipes for Linux Lambda container images. The repository does not publish prebuilt images.

## Script handlers

| Target | Handler and example Docker `CMD` | What changes |
|---|---|---|
| [Node.js 24](node/README.md) | `["index.handler"]`, CommonJS or ESM | Swap the native addon or use the AWS or Debian parent. Direct JSON decoding and restore hooks are separate opt-ins. |
| [Python 3.13](python/install.py) | `["app.handler"]`, `handler(event, context)` | Swap the native extension or use the AWS parent. AWS RIC 4.2.3 keeps its Python bootstrap and serializer. |
| [Ruby 3.4](ruby/rapid.rb) | `["app.handler"]`, `handler(event:, context:)` | Use the AWS parent. A build step adds a transport adapter to the RIC 3.2.1 gem. Its loader, marshaller and context stay in place. |
| [Perl](perl/start.pl) | `["app.handler"]`, subroutine in `app.pl` | Use the Debian parent with the AWS::Lambda 0.11.0 community bootstrap and context. |
| [R](r/start.R) | `["app.R::handler"]`, named arguments and optional `context` | Use the Debian parent. It sources the file and uses lambdr 1.2.5 for classification, argument mapping, context and serialization. |
| [Julia 1.11](julia/start.jl) | `["app.jl::handler"]`, `handler(event)` or `handler(event, context)` | Use the Julia parent. It passes JSON.jl values and an optional named tuple with `aws_request_id`, `deadline_ms` and other metadata. |
| [PowerShell 7.6](powershell/start.ps1) | `["app.ps1"]`, `["app.ps1::Function"]` or `["Module::Name::Function"]` | Use the PowerShell parent. It reuses AWS Labs' loader helpers, invocation convention and LambdaContext. |

For a Python application, build the parent from this repository's root.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/Dockerfile --target python -t universal-ric:python .
```

In your application Dockerfile, change the parent and keep your usual dependency installation, file copies and handler command.

```dockerfile
FROM universal-ric:python
COPY app.py /var/task/
CMD ["app.handler"]
```

Substitute `ruby`, `perl`, `r`, `julia` or `powershell` for `python` and use the command in the table. [Node has a separate Dockerfile](node/README.md). Files loaded by the script parents must define the handler without starting another invocation loop. Install application dependencies at build time. For Julia, instantiate your own project in a persistent depot such as `/opt/depot` so it works with a fresh `/tmp`.

### Keep the original Python base image

Build `--target python-client -t universal-ric:python-client` using the command above. After installing the RIC, add this line to the application Dockerfile.

```dockerfile
RUN --mount=from=universal-ric:python-client,target=/ric python /ric/install.py
```

The installer finds the active `runtime_client` extension, replaces it at the same path and checks that it loads. It expects CPython and a 4.x RIC. Only 3.13 with 4.2.3 was verified in Docker. With that AWS parent, the Python bootstrap checksum stayed unchanged and the bundled emulator invoked the handler successfully.

## Compiled handlers

Build your application in a [named Docker build context](https://docs.docker.com/build/building/context/#named-contexts). For example, from this repo, point the Go build at the directory containing your Go module.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/Dockerfile --target go --build-context app=../my-go-function \
  -t my-function:local .
```

This produces the **application image**. Docker copies the project into a build stage and leaves your local files alone. Supply a source-only application directory. Without `app`, these targets have no example handler to fall back to. For a self-contained smoke test, use `--build-context app=docker/go`.

| Target | Startup or build change | Expected project layout |
|---|---|---|
| [Go](go/main.go) | Keep `lambda.Start(handler)`. The build patches three methods in a private copy of aws-lambda-go v1.55.1 and links the Rust library using cgo. | `go.mod`, `go.sum` and a main package at the root. |
| [Rust](rust/example/main.rs) | Pass the same Tower service to `universal_bootstrap::run(service_fn(handler), before, after).await`. Uses lambda_runtime 1.5.0 context and response types. | [Cargo manifest](rust/example/Cargo.toml) and updated lockfile. The bootstrap path is `..` inside the build. Default binary `app`, overridable with `--build-arg RUST_BIN=name`. |
| [Swift](swift/Sources/App/main.swift) | Use `try await runBuffered(handler)` for a Codable closure or `runStreaming(handler)` for a Swift AWS Lambda Runtime 3.0.3 streaming handler. | Swift 6.2.3 package with `Package.resolved`, executable target `App` and sources under `Sources/App`. |
| [C++17](cpp/main.cpp) | Include `run.hpp` and call `fadews::run_handler(handler)`. The handler still receives and returns AWS Labs C++ 1.0.1 types. | `main.cpp` and headers. The example links the AWS response factories and discards the original transport. |
| [Dart](dart/main.dart) | Call `runBuffered(handler)` with the AWS Labs `Handler<T>`. Pass a JSON map or use a registered AWS event type. | `main.dart` and [pubspec](dart/pubspec.yaml). The pinned legacy SDK requires Dart 2.19.6 and unsound null safety. |
| [.NET 10](dotnet/Program.cs) | Supply an `HttpClient` using `Fadews.RuntimeTransport` to AWS `LambdaBootstrap`. Keep your handler delegate, serializer and `ILambdaContext`. | Executable [project](dotnet/App.csproj) referencing the binding and Amazon.Lambda.RuntimeSupport 2.3.1. Default command `App.dll`. |
| [Zig 0.13](zig/main.zig) | Pass `handler(allocator, invocation) ![]const u8` to `ric.run`. Return JSON bytes. | `main.zig` and imports. The standalone client supplies body, request ID, invocation ID and content type. |

To try another sample, use the matching target and `app=docker/<target>` except for Rust, which uses `app=docker/rust/example`. The [Dockerfile](Dockerfile) shows the exact files added to each build. Adapt its build stage for different layouts, extra libraries or application assets. The .NET path takes an executable bootstrap. An existing class-library handler can be referenced by that executable. A compiled binary by itself cannot be relinked by these recipes.

## Streaming and restore

The container suite verifies 8 MiB responses through **Node.js, .NET, Go, Perl, Rust and Swift**. Node and .NET retain the AWS stream writers. Go uses a reader, Perl a writer callback, Rust a `StreamResponse` with an HTTP metadata prelude, and Swift a `StreamingLambdaHandler`. The other eight Docker adapters are buffered. The [lower-level streaming probes](../README.md#streaming-responses) exercise separate APIs.

For snapshot-aware applications, initialize reusable state before the first poll. Clear state that cannot be cloned and reseed after restore. The custom hooks receive 32 fresh OS random bytes. Python and .NET retain the AWS registries and their native callback signatures. Obtain fresh entropy inside an AWS after-restore callback when needed.

| Host | Where to register hooks |
|---|---|
| Node.js | [Enable hooks at build time](node/README.md#snapstart) and export both callbacks from `lambda-snapstart.mjs`. |
| Python, .NET | Use the [AWS language hook registry](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-runtime-hooks.html). |
| Ruby | Define `LambdaHooks.before_snapshot` and `LambdaHooks.after_restore(seed)` when the handler loads. |
| R, Perl, Julia | Define `before_snapshot` and `after_restore` in the loaded application. |
| PowerShell | Supply `lambda-snapstart.ps1` with `Before-Snapshot` and `After-Restore`. |
| Go | Assign `lambda.UniversalBeforeSnapshot` and `lambda.UniversalAfterRestore` before `lambda.Start` in the adapted SDK build. |
| Rust, C++, Zig | Pass the callbacks after the handler to the startup function. |
| Swift, Dart | Pass `before` and `after` to the startup function. |

Define both callbacks when opting in. The hooks do not enable SnapStart or automatically repair application state. Check [AWS's container lifecycle requirements](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-runtime-hooks-custom.html) before deployment.

## Verification and limits

```sh
python3 docker/test.py                         # all 14
python3 docker/test.py --snapshot --skip-build # simulate restore before polling
python3 docker/test.py python go swift         # individual targets
```

The second command reuses the first run's images. Node.js builds its hook-enabled variants separately. The Go test checks that omitting the application directory fails even with a warm build cache.

Use a native Linux Docker builder for the target architecture. The examples use the Buildx Docker driver, which can resolve locally loaded parent tags. Select a single platform matching the function and use `--provenance=false` for the final build. Review the [Lambda image requirements](https://docs.aws.amazon.com/lambda/latest/dg/images-create.html). Builds download public toolchains and dependencies. For repeatability, pin the base image digests and retain application lockfiles.

The suite runs one worker as a non-root user on a read-only filesystem with writable `/tmp` and isolated loopback. It checks request IDs, a 5.5 MiB value, handler errors, warm reuse and replies with and without invocation IDs. The snapshot test checks that restore precedes polling. The [binding tests](../tests/snapstart.py) separately exercise reseeding and hook failures.

All 14 paths were tested on Linux ARM64. Node.js also ran under x86-64 emulation. No AWS deployment or real snapshot was used. Compatibility is limited to the signatures and SDK versions above. Multi-worker execution, custom middleware, other entrypoints and SDK feature parity are outside the test coverage. Only [Node.js has a Docker performance comparison](node/README.md#durable-replay-in-docker). The other [host benchmarks](../benchmarks/compare/README.md) measure different loops.
