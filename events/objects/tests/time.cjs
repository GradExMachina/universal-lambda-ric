// Run from the repository root. Read the same files as time.py.
const { readFileSync } = require("node:fs");
const { setImmediate } = require("node:timers/promises");
const { validate } = require("../../hosts/events.cjs");
const { SqsEvent } = require("../../../dist/objects/sqs.cjs");
async function run(size) {
  const b = readFileSync("dist/objects/sqs-" + size + ".json");
  const plain = () => JSON.parse(b.toString("utf8")).Records[9].body.length;
  const checked = () => { validate("sqs::SqsEvent", b); return plain(); };
  const typed = () => SqsEvent.parse(b).records[9].body.length;
  const tests = [plain, checked, typed];
  const times = tests.map(() => []);
  const reps = size > 512 ? 5 : 500;
  for (let round = 0; round < 12; ++round) {
    for (let offset = 0; offset < 3; ++offset) {
      const i = (round + offset) % 3;
      await setImmediate();
      const start = performance.now();
      for (let j = 0; j < reps; ++j)
        if (tests[i]() !== size) throw Error("wrong result");
      if (round >= 3) times[i].push((performance.now() - start) * 1000 / reps);
    }
  }
  console.log(["Node " + process.version, b.length,
    ...times.map(t => t.sort((a,b) => a-b)[4].toFixed(2))].join(","));
}
(async () => { for (const n of [512, 512 * 1024]) await run(n); })();
