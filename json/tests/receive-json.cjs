// SPDX-License-Identifier: Apache-2.0
const assert = require("node:assert/strict");
const { execFile } = require("node:child_process");
const { readFileSync } = require("node:fs");
const { createServer } = require("node:http");
const test = require("node:test");
const { promisify } = require("node:util");
const { gunzipSync } = require("node:zlib");

const invoke = promisify(execFile);
const finalPage = gunzipSync(readFileSync("results/all/fixtures/8.in.gz"));
const base = "/2018-06-01/runtime/invocation/";

for (const [label, type, body, expected, attempt] of [
  ["final durable page", "application/json", finalPage, 41, "attempt-1"],
  ["JSON null without an invocation ID", "application/json", "null", 0, ""],
  ["invalid JSON", "application/json", "{", null, "attempt-2"],
  ["non-JSON content type", "text/plain", "123", null, "attempt-3"],
]) {
  test(label, async () => {
    const calls = [];
    const server = createServer((req, res) => {
      const call = { method: req.method, url: req.url, headers: req.headers, body: "" };
      calls.push(call);
      if (req.method === "GET") {
        if (attempt) res.setHeader("Lambda-Runtime-Invocation-Id", attempt);
        res.writeHead(200, {
          "Content-Type": type, "Content-Length": Buffer.byteLength(body),
          "Lambda-Runtime-Aws-Request-Id": "demo",
        }).end(body);
      } else {
        req.setEncoding("utf8");
        req.on("data", chunk => { call.body += chunk; });
        req.on("end", () => res.writeHead(202, { "Content-Length": 0 }).end());
      }
    });
    await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
    try {
      // Responses block on the API acknowledgement, so use a separate process.
      const endpoint = "127.0.0.1:" + server.address().port;
      await invoke(process.execPath, ["examples/receive-json.cjs"], {
        env: { ...process.env, AWS_LAMBDA_RUNTIME_API: endpoint }, timeout: 10000,
      });
      assert.equal(calls.length, 2);
      const [poll, post] = calls;
      assert.equal(poll.method, "GET");
      assert.equal(poll.url, base + "next");
      assert.equal(post.method, "POST");
      assert.equal(post.headers["lambda-runtime-invocation-id"] ?? "", attempt);
      const result = JSON.parse(post.body);
      if (expected === null) {
        assert.equal(post.url, base + "demo/error");
        assert.equal(post.headers["lambda-runtime-function-error-type"], "Runtime.InvalidEvent");
        assert.equal(result.errorType, "Runtime.InvalidEvent");
      } else {
        assert.equal(post.url, base + "demo/response");
        assert.equal(result, expected);
      }
    } finally {
      server.closeAllConnections();
      server.close();
    }
  });
}
