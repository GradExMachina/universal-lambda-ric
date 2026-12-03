const assert = require("node:assert/strict");
const fs = require("node:fs");
const ric = require("../../dist/rapid-client.node");

async function main() {
  const mode = process.env.SNAP_TEST;
  if (mode) {
    const snapstart = require("../../bindings/node/snapstart.cjs");
    await snapstart(ric, async () => {
      console.log("before");
      if (mode === "before") throw Error(mode);
    }, async seed => {
      assert.equal(seed.length, 32);
      console.log("after", seed.subarray(0, 8).toString("hex"));
      if (mode === "after") throw Error(mode);
    });
    console.log("ready");
    return;
  }
  ric.initError("Init", "{}");
  ric.restoreNext();
  ric.restoreError("Restore", "{}");
  for (let attempt = 1; attempt <= 4; attempt++) {
    const { headers: h, body } = await ric.receive();
    assert(Buffer.isBuffer(body));
    assert.equal(h["lambda-runtime-aws-tenant-id"], "tenant");
    assert.equal(h["lambda-runtime-deadline-ms"], 1900000000000);
    assert.equal(h["lambda-runtime-trace-id"], "trace-123");
    assert.equal(h["lambda-runtime-invoked-function-arn"], "arn:example");
    assert.equal(h["lambda-runtime-client-context"], "context");
    assert.equal(h["lambda-runtime-cognito-identity"], "identity");
    const id = h["lambda-runtime-aws-request-id"];
    const inv = h["lambda-runtime-invocation-id"];
    const kind = h["content-type"];
    if (attempt === 1) ric.respond(id, body, kind, inv);
    else if (attempt === 2) ric.reportError(id, "{}", "trace", inv, "Handler");
    else {
      const stream = ric.openStream(id, kind, inv);
      ric.writeStream(stream, Buffer.from("first"));
      assert.equal(fs.readSync(0, Buffer.alloc(1)), 1);
      if (attempt === 3) {
        ric.writeStream(stream, Buffer.alloc(0));
        for (let i = 0; i < 4; i++) ric.writeStream(stream, body);
        ric.finishStream(stream, "", "");
      } else ric.finishStream(stream, "Midstream", "{}");
      assert.throws(() => ric.writeStream(stream, body), /Runtime API error -4/);
    }
  }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
