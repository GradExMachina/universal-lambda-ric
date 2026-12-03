PYTHON ?= python3
PYTHON_CONFIG ?= python3-config
NODE ?= node
CARGO ?= cargo
CARGO_TARGET_DIR := $(CURDIR)/target
export CARGO_TARGET_DIR

.PHONY: all rust node ffi python cpp test check
all: rust node ffi python cpp

dist:
	mkdir -p dist

rust: | dist
	$(CARGO) build --locked --release --examples
	cp target/release/examples/bootstrap dist/bootstrap

node: | dist
	$(CARGO) build --locked --release -p fadews-ric-node
	cp target/release/libfadews_ric_node.so dist/rapid-client.node.tmp
	mv dist/rapid-client.node.tmp dist/rapid-client.node

ffi: | dist
	$(CARGO) build --locked --release -p fadews-ric-ffi
	cp target/release/libfadews_ric_ffi.so dist/libfadews_ric_ffi.so.tmp
	mv dist/libfadews_ric_ffi.so.tmp dist/libfadews_ric_ffi.so

python: ffi
	$(CC) -std=gnu11 -Wall -Wextra -Werror -fPIC -shared -O3 -Wl,--exclude-libs,ALL -Wl,--gc-sections -Iinclude $$($(PYTHON_CONFIG) --includes) bindings/python/module.c target/release/libfadews_ric_ffi.a -o dist/runtime_client.abi3.so.tmp
	mv dist/runtime_client.abi3.so.tmp dist/runtime_client.abi3.so

cpp: ffi
	$(CXX) -std=c++17 -Wall -Wextra -Werror -O3 -Iinclude tests/probes/cpp.cpp -Ldist -lfadews_ric_ffi -Wl,-rpath,'$$ORIGIN' -o dist/cpp-probe

test: all
	$(CARGO) test --locked
	NODE=$(NODE) $(PYTHON) tests/conformance.py
	$(NODE) --test tests/node-legacy.mjs
	RIC_NATIVE_CLIENT=rust NATIVE_DIR=$(CURDIR)/dist $(PYTHON) -c 'import runpy; runpy.run_path("tests/python-legacy.py")["test_contract"]()'

check:
	$(CARGO) fmt --all --check
	$(CARGO) clippy --locked --workspace --release -- -D warnings

GO ?= go
RUBY ?= ruby
DOTNET ?= dotnet

.PHONY: go dotnet test-all
go: ffi
	cd bindings/go && $(GO) build -buildvcs=false -o ../../dist/go-probe ./probe && $(GO) vet -buildvcs=false ./...

dotnet: ffi
	$(DOTNET) build tests/probes/dotnet/Probe.csproj -c Release -o dist/dotnet --disable-build-servers
	cp dist/libfadews_ric_ffi.so dist/dotnet/

test-all: test go dotnet
	$(PYTHON) tests/conformance.py dist/go-probe
	$(PYTHON) tests/conformance.py $(RUBY) tests/probes/ruby.rb
	$(PYTHON) tests/conformance.py $(DOTNET) dist/dotnet/Probe.dll

.PHONY: node-json json
node-json: | dist
	mkdir -p dist/json
	$(CARGO) build --locked --release --target-dir target/json -p fadews-ric-node --features json
	cp target/json/release/libfadews_ric_node.so dist/json/rapid-client.node

json: | dist
	mkdir -p dist/json
	$(CARGO) build --locked --release --target-dir target/json -p fadews-ric-ffi -p fadews-ric-node --features json
	cp target/json/release/libfadews_ric_node.so dist/json/rapid-client.node
	$(CC) -std=gnu11 -Wall -Wextra -Werror -fPIC -shared -O3 -Wl,--exclude-libs,ALL -Wl,--gc-sections -DFADEWS_JSON -Iinclude $$($(PYTHON_CONFIG) --includes) bindings/python/module.c target/json/release/libfadews_ric_ffi.a -o dist/json/runtime_client.abi3.so

TSC ?= tsc

.PHONY: test-json test-models
test-json: json
	$(CARGO) test --locked -p fadews-json
	$(NODE) json/tests/node.cjs
	$(NODE) --test json/tests/receive-json.cjs
	PYTHONPATH=dist/json:json/generated $(PYTHON) json/tests/python_client.py

test-models: test-json
	$(PYTHON) json/generate.py --check
	$(TSC) --noEmit --strict --target es2020 json/tests/model.ts
	mkdir -p dist/gotest
	cp json/generated/model.go json/tests/model_test.go json/tests/event.json dist/gotest/
	cd dist/gotest && $(GO) test model.go model_test.go
	$(CXX) -std=c++17 -Wall -Wextra -Werror -Ijson/generated -Idist/include json/tests/model.cpp -o dist/model-test
	dist/model-test
	$(RUBY) json/tests/model.rb
	$(DOTNET) build json/tests/ModelTest.csproj -c Release -o dist/model-test-cs --disable-build-servers
	$(DOTNET) dist/model-test-cs/ModelTest.dll

SWIFTC ?= swiftc
.PHONY: swift
swift: ffi
	$(SWIFTC) -O -Ibindings/swift -Ldist -Xlinker -rpath -Xlinker '$$ORIGIN' bindings/swift/RIC.swift json/generated/Model.swift benchmarks/compare/swift/Sources/Upstream/Replay.swift tests/probes/swift.swift -o dist/swift-probe

R_CPPFLAGS ?= $(shell R CMD config --cppflags)
.PHONY: r
r: ffi
	$(CC) -std=c11 -Wall -Wextra -Werror -fPIC -shared -O3 -Iinclude $(R_CPPFLAGS) bindings/r/ric.c -Ldist -lfadews_ric_ffi -Wl,-rpath,'$$ORIGIN' -o dist/ric_r.so

DART ?= dart
.PHONY: dart
dart: ffi
	cd bindings/dart && $(DART) pub get && $(DART) compile exe probe.dart -o ../../dist/dart-probe

.PHONY: zig test-expanded
zig: | dist
	zig build-exe -O ReleaseFast -femit-bin=dist/zig-bootstrap experiments/zig/bootstrap.zig

test-expanded: test-all swift r dart zig
	julia --startup-file=no --project=bindings/julia -e 'using Pkg; Pkg.instantiate()'
	$(PYTHON) tests/conformance.py dist/zig-bootstrap protocol-test
	$(PYTHON) tests/conformance.py dist/swift-probe
	$(PYTHON) tests/conformance.py dist/dart-probe
	$(PYTHON) tests/conformance.py Rscript --vanilla tests/probes/r.R
	$(PYTHON) tests/conformance.py perl tests/probes/perl.pl
	$(PYTHON) tests/conformance.py julia --startup-file=no --project=bindings/julia tests/probes/julia.jl
	$(PYTHON) tests/conformance.py pwsh -NoProfile -NonInteractive -File tests/probes/powershell.ps1
	NODE=$(NODE) DOTNET=$(DOTNET) RUBY=$(RUBY) $(PYTHON) tests/snapstart.py

.PHONY: test-extra-models
test-extra-models:
	$(PYTHON) json/generate.py --check
	$(DART) json/tests/model.dart
	julia --startup-file=no --project=bindings/julia json/tests/model.jl
	Rscript --vanilla json/tests/model.R
	perl json/tests/model.pl
	pwsh -NoProfile -NonInteractive -File json/tests/model.ps1
	zig test --dep model -Mroot=json/tests/model.zig -Mmodel=json/generated/model.zig

# AWS event decoders are a separate std-enabled library. Default builds
# and the generic JSON addons don't link it.
EVENTS_CARGO = --locked --manifest-path events/Cargo.toml --target-dir target/events
NODE_INCLUDE ?= /usr/include/node
.PHONY: events events-node test-events
events: | dist
	mkdir -p dist/events
	$(CARGO) build $(EVENTS_CARGO) --release
	cp target/events/release/libuniversal_ric_events.so dist/events/libuniversal_ric_events.so.tmp
	mv dist/events/libuniversal_ric_events.so.tmp dist/events/libuniversal_ric_events.so

events-node: events
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -fPIC -shared -Iinclude -I$(NODE_INCLUDE) events/hosts/node.c -Ldist/events -luniversal_ric_events -Wl,-rpath,'$$ORIGIN' -o dist/events/check.node

test-events: events-node json
	$(CARGO) test $(EVENTS_CARGO) --release --test typed
	$(PYTHON) events/catalog.py --check
	PYTHONPATH=dist/json:events:events/hosts $(PYTHON) events/tests/check.py
	$(NODE) events/tests/node.cjs

.PHONY: event-models
event-models:
	$(PYTHON) events/generate.py

.PHONY: events-r test-event-hosts
events-r: events
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -fPIC -shared -Iinclude $(R_CPPFLAGS) events/hosts/r.c -Ldist/events -luniversal_ric_events -Wl,-rpath,'$$ORIGIN' -o dist/events/check_r.so

test-event-hosts: events-r ffi
	DART=$(DART) DOTNET=$(DOTNET) bash events/tests/hosts.sh

MYPY ?= mypy
.PHONY: test-event-models
test-event-models: event-models
	$(TSC) --noEmit --strict --module node16 --types node $(if $(TYPE_ROOTS),--typeRoots $(TYPE_ROOTS)) events/tests/model.cts
	MYPYPATH=dist/events $(MYPY) --cache-dir dist/mypy --python-version 3.12 dist/events/aws_events.pyi events/tests/types_python.py
	PYTHONPATH=events:$(PYTHONPATH) $(PYTHON) events/tests/schema.py

.PHONY: event-objects event-objects-node event-objects-r test-event-objects
event-objects: | dist
	$(PYTHON) events/native.py
	$(CARGO) build --release $(EVENTS_CARGO) -p ric-objects
	cp target/events/release/libric_objects.so dist/objects/libric_objects.so.tmp
	mv dist/objects/libric_objects.so.tmp dist/objects/libric_objects.so

event-objects-node: event-objects
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -fPIC -shared -Idist/objects -I$(NODE_INCLUDE) events/objects/hosts/node.c -Ldist/objects -lric_objects -Wl,-rpath,'$$ORIGIN' -o dist/objects/objects.node

event-objects-r: event-objects
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -fPIC -shared -Idist/objects $(R_CPPFLAGS) events/objects/hosts/r.c -Ldist/objects -lric_objects -Wl,-rpath,'$$ORIGIN' -o dist/objects/objects_r.so

test-event-objects: event-objects-node event-objects-r
	$(CARGO) test $(EVENTS_CARGO) --test typed
	$(CARGO) test $(EVENTS_CARGO) -p ric-objects
	NODE=$(NODE) PYTHON=$(PYTHON) DART=$(DART) DOTNET=$(DOTNET) bash events/objects/tests/run.sh

.PHONY: bench-event-objects
bench-event-objects: event-objects-node events-node
	NODE=$(NODE) PYTHONPATH=dist/objects:events/hosts $(PYTHON) events/objects/tests/compare.py

.PHONY: test-event-object-types
test-event-object-types: event-objects
	$(TSC) --noEmit --strict --module node16 --types node $(if $(TYPE_ROOTS),--typeRoots $(TYPE_ROOTS)) events/objects/tests/types.cts
	MYPYPATH=dist/objects $(MYPY) --cache-dir dist/mypy --python-version 3.12 dist/objects/sqs.py events/objects/tests/types_python.py
