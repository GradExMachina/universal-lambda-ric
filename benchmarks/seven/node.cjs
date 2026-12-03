const c = require("../../dist/rapid-client.node");
const [n, chunks] = process.argv.slice(2).map(Number);

async function main() {
  for (let i = 0; i < n; ++i) {
    const { headers: h, body } = await c.receive();
    const id = h["lambda-runtime-aws-request-id"];
    const inv = h["lambda-runtime-invocation-id"];
    const kind = h["content-type"];
    if (!chunks) c.respond(id, body, kind, inv);
    else {
      const s = c.openStream(id, kind, inv);
      for (let j = 0; j < chunks; ++j) c.writeStream(s, body);
      c.finishStream(s, "", "");
    }
  }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
