// The unmodified handler runs under all three AWS bootstraps.
exports.handler = async (event, context) => {
  const ops = event.InitialExecutionState.Operations;
  let n = ops.length;
  for (const op of ops) if (op.StepDetails) n += op.StepDetails.Result.length;
  return {id: context.awsRequestId, total: n};
};

// Run the mock Runtime API in a separate Node process from the handler.
async function replay(mode) {
  const assert = require("node:assert/strict");
  const {readFileSync, readlinkSync} = require("node:fs");
  const {gunzipSync} = require("node:zlib");
  const {spawn} = require("node:child_process");
  const {once} = require("node:events");
  const {createServer} = require("node:http");
  const events = Array.from({length: 9}, (_, i) =>
    gunzipSync(readFileSync("/fixtures/" + i + ".in.gz")));
  assert.equal(events.reduce((n, b) => n + b.length, 0), 26002281);
  const completed = Promise.withResolvers();
  const ms = [];
  let start;
  const server = createServer((req, res) => serve(req, res).catch(completed.reject));

  async function serve(req, res) {
    const i = ms.length % 9;
    const id = "event-" + ms.length;
    const path = "/2018-06-01/runtime/invocation/";
    if (req.method === "GET") {
      assert.equal(req.url, path + "next");
      assert.equal(start, undefined);
      assert.equal(/^fadews-node\//.test(req.headers["user-agent"]), mode !== "stock");
      res.writeHead(200, {
        "Content-Type": "application/json",
        "Content-Length": events[i].length,
        "Lambda-Runtime-Aws-Request-Id": id,
        "Lambda-Runtime-Deadline-Ms": String(Date.now() + 30000),
        "Lambda-Runtime-Invoked-Function-Arn": "arn:aws:lambda:us-east-1:123456789012:function:demo",
        "Lambda-Runtime-Trace-Id": "Root=1-00000000-000000000000000000000001;Sampled=0",
      });
      start = performance.now();
      res.end(events[i]);
      return;
    }
    assert.equal(req.method, "POST");
    assert.equal(req.url, path + id + "/response");
    let body = "";
    for await (const part of req) body += part;
    ms.push(performance.now() - start);
    start = undefined;
    assert.deepEqual(JSON.parse(body), {id, total: 1 + 5*i + 4*i*180226});
    if (ms.length === 63) completed.resolve();
    res.writeHead(202, {"Content-Length": 0}).end();
  }

  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const child = spawn("/lambda-entrypoint.sh", ["bench.handler"], {
    env: {...process.env,
      AWS_LAMBDA_RUNTIME_API: "127.0.0.1:" + server.address().port,
      AWS_LAMBDA_FUNCTION_MEMORY_SIZE: "1024", AWS_LAMBDA_FUNCTION_NAME: "demo",
      AWS_LAMBDA_FUNCTION_VERSION: "1", AWS_LAMBDA_LOG_GROUP_NAME: "demo",
      AWS_LAMBDA_LOG_STREAM_NAME: "bench",
    },
    stdio: ["ignore", "ignore", "inherit"],
  });
  child.on("error", completed.reject);
  child.on("exit", code => completed.reject(Error("runtime exited: " + code)));
  const timer = setTimeout(() => completed.reject(Error("timed out")), 60000);
  try {
    await completed.promise;
    const status = readFileSync("/proc/" + child.pid + "/status", "utf8");
    // Make sure this is Node, not the shell wrapper or the mock.
    assert.equal(readlinkSync("/proc/" + child.pid + "/exe"), process.execPath);
    const peakKiB = Number(status.match(/^VmHWM:\s+(\d+) kB$/m)[1]);
    console.log(JSON.stringify({mode, node: process.version, arch: process.arch, peakKiB, ms}));
  } finally {
    clearTimeout(timer);
    child.kill("SIGKILL");
    server.closeAllConnections();
    server.close();
  }
}

if (require.main === module)
  replay(process.argv[2]).catch(e => { console.error(e); process.exitCode = 1; });
