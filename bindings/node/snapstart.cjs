// Call once from a custom bootstrap before polling. Hooks can be async.
const fs = require("node:fs");
module.exports = async function snapstart(client, before, after) {
  if (process.env.AWS_LAMBDA_INITIALIZATION_TYPE !== "snap-start") return;
  try {
    await before();
  } catch (e) {
    client.initError("Runtime.BeforeSnapshotError", '{"errorMessage":"Before snapshot failed"}');
    throw e;
  }
  client.restoreNext();
  try {
    const fd = fs.openSync("/dev/urandom", "r");
    const seed = Buffer.alloc(32);
    try {
      if (fs.readSync(fd, seed) !== seed.length) throw Error("short entropy read");
    } finally { fs.closeSync(fd); }
    await after(seed);
  } catch (e) {
    client.restoreError("Runtime.AfterRestoreError", '{"errorMessage":"After restore failed"}');
    throw e;
  }
};
