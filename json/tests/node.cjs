const assert = require("node:assert/strict");
const fs = require("node:fs");
const http = require("node:http");
const b = x => Buffer.from(x);

async function main() {
  const events = [
    ["application/json", "null"],
    ["application/json", "bad"],
    ["text/plain", "123"],
    ["application/json", "[42]"],
  ];
  let i = 0;
  const server = http.createServer((req, res) => {
    const [type, body] = events[i++];
    res.writeHead(200, {
      "Content-Type": type, "Content-Length": body.length,
      "Lambda-Runtime-Aws-Request-Id": "req",
      "Lambda-Runtime-Invocation-Id": String(i)
    }).end(body);
  });
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  try {
    process.env.AWS_LAMBDA_RUNTIME_API = "127.0.0.1:" + server.address().port;
    const c = require("../../dist/json/rapid-client.node");
    const context = fs.readFileSync("json/tests/context.json");
    const expected = JSON.parse(fs.readFileSync("json/tests/event.json"));
    assert.deepEqual(c.parseEvent(b("[1,2,3]"), context), expected);
    assert.throws(() => c.parseEvent(b("0"), b("{}")));
    const oversized = b(context.toString().replace("1900000000000", "9007199254740993"));
    assert.throws(() => c.parseEvent(b("0"), oversized));
    for (const text of ['null', '-0', '1.2345678901234567', '18446744073709551616',
      '{"__proto__":{},"x":1,"x":2}', '["a\\u0000🪿",false,true]', '{"a\\u0000b":[]}' ])
      assert.deepEqual(c.parseJson(b(text)), JSON.parse(text));
    for (const text of ["", "false true", "{", "[1,]", "NaN"])
      assert.throws(() => c.parseJson(b(text)));
    assert.throws(() => c.parseJson("text"));
    const results = [];
    for (let j = 0; j < events.length; ++j) {
      const result = await c.receiveJson();
      assert.equal(result.headers["lambda-runtime-invocation-id"], String(j+1));
      results.push(result);
    }
    assert.equal(results[0].payload, null);
    assert.deepEqual(results[1].body, b("bad"));
    assert.deepEqual(results[2].body, b("123"));
    assert.deepEqual(results[3].payload, [42]);
    console.log("PASS Node visitor, typed event and fused receive");
  } finally { server.closeAllConnections(); server.close(); }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
