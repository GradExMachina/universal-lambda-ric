const assert = require("node:assert/strict");
const fs = require("node:fs");
const c = require("../../dist/json/rapid-client.node");
const [path, mode] = process.argv.slice(2);
const b = fs.readFileSync(path);
const text = mode === "predecoded" ? b.toString("utf8") : null;
const parse = {
  serde: () => c.parseJson(b),
  builtin: () => JSON.parse(b.toString("utf8")),
  predecoded: () => JSON.parse(text),
}[mode];
const ns = [];
for (let i = -5; i < 20; i++) {
  const t = process.hrtime.bigint();
  let obj = parse();
  const elapsed = Number(process.hrtime.bigint() - t);
  if (i >= 0) ns.push(elapsed);
  if (i === 19) assert.deepEqual(obj, JSON.parse(b.toString("utf8")));
  obj = null;
}
console.log(JSON.stringify(ns));
