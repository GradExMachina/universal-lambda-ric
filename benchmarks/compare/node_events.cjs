// Each process runs one case so loading the model library cannot affect the control.
const client = require("../../dist/json/rapid-client.node");
const ctx = require("node:fs").readFileSync("json/tests/context.json");
const [model, path, , count] = process.argv.slice(2);
const events = ["fused-loaded", "loaded", "checked-direct", "validated"].includes(path)
  ? require("../../events/hosts/events.cjs") : null;

function total(payload) {
  if (model === "sqs::SqsEvent") return payload.Records[0].body.length;
  const ops = payload.InitialExecutionState.Operations;
  let n = ops.length;
  for (const op of ops) if (op.StepDetails) n += op.StepDetails.Result.length;
  return n;
}

async function main() {
  const fused = path.startsWith("fused");
  for (let i = 0; i < Number(count); i++) {
    const e = fused ? await client.receiveJson() : await client.receive();
    if (path === "checked-direct") events.validate(model, e.body);
    const value = fused ? e : path === "validated"
      ? events.parseEvent(model, e.body, ctx) : client.parseEvent(e.body, ctx);
    if (!fused && value.context.identity.identityPoolId !== "pool")
      throw Error("unexpected context");
    client.done(e.headers["lambda-runtime-aws-request-id"], String(total(value.payload)));
  }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
