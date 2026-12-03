// Run inside the final image. Only the test target contains this file.
const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { createServer } = require("node:http");
const test = require("node:test");
const aws = process.argv[2] === "aws";
const entrypoint = aws ? "/lambda-entrypoint.sh" : "/opt/universal-ric/entrypoint";
const base = "/2018-06-01/runtime/";
const invocation = base + "invocation/";
const large = "x".repeat(5.5 * 1024 * 1024);

async function run(handler, cases, snap = false) {
  let index = 0;
  let polling = false;
  let restored = false;
  let token;
  const first = Promise.withResolvers();
  const result = Promise.withResolvers();
  const server = createServer((req, res) => serve(req, res).catch(result.reject));

  async function serve(req, res) {
    if (req.url === base + "restore/next") {
      assert.equal(req.method, "GET");
      assert(snap && !restored && !polling);
      restored = true;
      res.writeHead(200, {"Content-Length": 0}).end();
      return;
    }
    if (req.url === "/first") {
      await first.promise;
      res.end();
      return;
    }
    const c = cases[index];
    if (!c) return; // worker can start its next long poll immediately
    // Deliberately reuse a request ID with distinct attempt IDs.
    const attempt = c.noAttempt ? "" : "attempt-" + index;
    if (req.method === "GET") {
      assert.equal(restored, snap);
      assert(!polling && !c.init);
      polling = true;
      assert.equal(req.url, invocation + "next");
      assert.match(req.headers["user-agent"], /^fadews-node\//);
      const body = JSON.stringify(c.event);
      if (attempt) res.setHeader("Lambda-Runtime-Invocation-Id", attempt);
      res.writeHead(200, {
        "Content-Type": c.type || "application/json",
        "Content-Length": Buffer.byteLength(body),
        "Lambda-Runtime-Aws-Request-Id": "request",
        "Lambda-Runtime-Deadline-Ms": String(Date.now() + 120000),
        "Lambda-Runtime-Invoked-Function-Arn": "arn:example",
        "Lambda-Runtime-Aws-Tenant-Id": "tenant",
        "Lambda-Runtime-Client-Context": '{"test":true}',
        "Lambda-Runtime-Trace-Id": "Root=test;Sampled=0",
      }).end(body);
      return;
    }
    assert.equal(req.method, "POST");
    const suffix = c.error ? "error" : "response";
    assert.equal(req.url, c.init ? base + "init/error" : invocation + "request/" + suffix);
    if (!c.init) {
      assert(polling);
      // The npm 4.0.2 wrapper doesn't pass the optional invocation ID.
      if (aws) assert.equal(req.headers["lambda-runtime-invocation-id"] ?? "", attempt);
    }
    const parts = [];
    for await (const part of req) {
      parts.push(part);
      if (c.stream) first.resolve();
    }
    const received = Buffer.concat(parts);
    if (c.stream) {
      assert.equal(req.headers["lambda-runtime-function-response-mode"], "streaming");
      assert.equal(received.subarray(0, 5).toString(), "first");
      assert.deepEqual(received.subarray(5), Buffer.alloc(8 * 1024 * 1024, 97));
    } else {
      const body = JSON.parse(received);
      if (snap) {
        assert.match(body, /^[0-9a-f]{64}$/);
        token = body;
      } else if (c.init) assert(body.errorMessage.includes(handler));
      else if (c.error) assert.equal(body.errorMessage, "example failure");
      else if (handler === "plain.handler") assert.deepEqual(body, {event: c.event, id: "request"});
      else assert.deepEqual(body, {
        value: c.event?.large ? large.length : c.event, requests: "request",
        remaining: true, tenant: "tenant", client: {test: true},
      });
    }
    polling = false;
    res.writeHead(202, {"Content-Length": 0}).end();
    if (++index === cases.length) result.resolve(token);
  }

  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const child = spawn(entrypoint, [handler], {
    env: { ...process.env,
      AWS_LAMBDA_INITIALIZATION_TYPE: snap ? "snap-start" : "on-demand",
      AWS_LAMBDA_RUNTIME_API: "127.0.0.1:" + server.address().port,
      AWS_LAMBDA_FUNCTION_MEMORY_SIZE: "1024", AWS_LAMBDA_FUNCTION_NAME: "demo",
      AWS_LAMBDA_FUNCTION_VERSION: "1", AWS_LAMBDA_LOG_GROUP_NAME: "demo",
      AWS_LAMBDA_LOG_STREAM_NAME: "test",
    },
    stdio: ["ignore", "pipe", "pipe"],
  });
  let log = "";
  for (const stream of [child.stdout, child.stderr])
    stream.on("data", bytes => { log = (log + bytes.toString()).slice(-1024); });
  child.on("error", result.reject);
  child.on("exit", code => result.reject(Error("runtime exited: " + code + " " + log)));
  // Allow slow emulated architectures to run the same tests.
  const timeout = setTimeout(() => result.reject(Error("runtime timed out at event " + index + " " + log)), 120000);
  try {
    return await result.promise;
  } finally {
    clearTimeout(timeout);
    child.kill("SIGKILL");
    server.closeAllConnections();
    server.close();
  }
}

test("ESM handler, context, retry IDs, V8 fallback, errors and warm reuse", () =>
  run("index.handler", [
    {event: null, noAttempt: true}, {event: false}, {event: 0},
    {event: "text", type: "text/plain"}, {event: "\ud800"},
    {event: {large}}, {event: {fail: true}, error: true},
    {event: {"message": "hello again!"}},
  ]));
test("CommonJS handler and CMD", () => run("plain.handler", [{event: [42]}]));
test("first chunk arrives before the remaining 8 MiB", () =>
  run("index.stream", [{event: {}, stream: true}]));
test("missing handler reports init/error", () => run("index.absent", [{init: true}]));
if (process.argv[3] === "1") {
  test("simulated restores reseed before the first invocation", async () => {
    const restore = () => run("lambda-snapstart.handler", [{event: {}}], true);
    assert.notEqual(await restore(), await restore());
  });
}
