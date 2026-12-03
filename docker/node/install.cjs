// SPDX-License-Identifier: Apache-2.0
// Runs only at image build time. Fail on unfamiliar upstream bundles.
const fs = require("node:fs");
const path = require("node:path");

const [directory, mode = "legacy", hooks = "0"] = process.argv.slice(2);
if (!directory || !["legacy", "receiveJson"].includes(mode) || !["0", "1"].includes(hooks))
  throw new Error("Usage: node install.cjs <RIC directory> [legacy|receiveJson] [0|1]");

const entry = path.join(directory, "index.mjs");
let source = fs.readFileSync(entry, "utf8");
const poll = "return this.nativeClient.next();";
const decode = "const event = JSON.parse(invocationRequest.bodyJson);";
for (const part of [poll, decode, 'cjsRequire("./rapid-client.node")',
                    "this.nativeClient.done(", "this.nativeClient.error("]) {
  if (source.split(part).length !== 2)
    throw new Error("Unsupported Node.js RIC bootstrap. Check its native client interface.");
}

// Make a wrong architecture, missing runtime dependency or incomplete addon
// fail the build. Initialization needs an endpoint but does not open a socket.
process.env.AWS_LAMBDA_RUNTIME_API = "127.0.0.1:1";
const client = require("./rapid-client.node");
for (const method of ["next", "done", "error", "receiveJson"]) {
  if (typeof client[method] !== "function") throw new Error("Incomplete addon");
}

if (mode === "receiveJson") {
  source = source.replace(poll, "return this.nativeClient.receiveJson();")
    .replace(decode, `const event = Object.hasOwn(invocationRequest, "payload")
      ? invocationRequest.payload
      : JSON.parse(invocationRequest.bodyJson ?? invocationRequest.body.toString("utf8"));`);
  // Preserve the alternative HTTP poller's bodyJson and fall back to V8 if
  // Serde returns bytes. Keep AWS's context, handler loader and stream writer.
}
if (hooks === "1") {
  const start = "const runtime = await createRuntime();\n    await runtime.start();";
  if (source.split(start).length !== 2 || /restore\/next|snap-start/i.test(source))
    throw new Error("Unsupported Node.js RIC lifecycle");
  source = source.replace(start, `const runtime = await createRuntime();
    if (process.env.AWS_LAMBDA_INITIALIZATION_TYPE === "snap-start") {
      try {
        await cjsRequire("./universal-snapstart.cjs").fromTaskRoot(
          cjsRequire("./rapid-client.node"), isMultiConcurrentMode());
      } catch (error) {
        console.error(error);
        process.exit(1);
      }
    }
    await runtime.start();`);
  fs.copyFileSync(path.join(__dirname, "snapstart.cjs"), path.join(directory, "universal-snapstart.cjs"));
}
if (mode !== "legacy" || hooks === "1") fs.writeFileSync(entry, source);
fs.copyFileSync(path.join(__dirname, "rapid-client.node"), path.join(directory, "rapid-client.node"));
fs.cpSync(path.join(__dirname, "licenses"), path.join(directory, "universal-ric-licenses"),
          { recursive: true });
console.log("Installed Rust Node client with", mode, "decoding in", directory);
