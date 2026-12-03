const c = require(process.env.BENCH_NODE_ADDON || "../../../dist/json/rapid-client.node");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const [mode, count, path] = process.argv.slice(2);
const serde = process.env.PARSER === "serde";

function total(d) {
  const ops = d.InitialExecutionState.Operations;
  let n = ops.length;
  for (const op of ops) if (op.StepDetails) n += op.StepDetails.Result.length;
  return n;
}

async function main() {
  if (mode === "replay") {
    for (let i = 0; i < Number(count); ++i) {
      const e = serde ? await c.receiveJson() : await c.next();
      const sum = total(serde ? e.payload : JSON.parse(e.bodyJson));
      if (process.env.BENCH_COMPARE) {
        c.done(e.headers["lambda-runtime-aws-request-id"], String(sum));
        continue;
      }
      c.respond(e.headers["lambda-runtime-aws-request-id"],
                Buffer.from(String(sum)), "application/json", "");
    }
    return;
  }
  const bytes = fs.readFileSync(path);
  const empty = Buffer.from("null");
  const samples = [];
  for (let i = 0; i < Number(count); ++i) {
    const t = process.hrtime.bigint();
    if (mode === "context") {
      const e = c.parseEvent(empty, bytes);
      samples.push(Number(process.hrtime.bigint() - t));
      assert.equal(e.context.identity.identityPoolId, "pool");
      assert.equal(e.payload, null);
    } else {
      const d = serde ? c.parseJson(bytes) : JSON.parse(bytes.toString("utf8"));
      samples.push(Number(process.hrtime.bigint() - t));
      if (mode === "objects") assert.equal(d[9999].id, 9999);
      else assert.equal(total(d), 41 + 32 * 180226);
    }
  }
  console.log(JSON.stringify(samples));
}
main().catch(e => { console.error(e); process.exitCode = 1; });
