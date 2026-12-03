// SPDX-License-Identifier: Apache-2.0
// Handle one invocation. Set AWS_LAMBDA_RUNTIME_API before loading the addon.
const ric = require("../dist/json/rapid-client.node");

async function once() {
  const event = await ric.receiveJson();
  const id = event.headers["lambda-runtime-aws-request-id"];
  const attempt = event.headers["lambda-runtime-invocation-id"] ?? "";

  // Invalid JSON or a different media type gives us event.body (a Buffer).
  // Check for the property so null, false and 0 remain valid payloads.
  if (!Object.hasOwn(event, "payload")) {
    const type = "Runtime.InvalidEvent";
    const error = JSON.stringify({ errorType: type, errorMessage: "Expected a JSON event" });
    ric.reportError(id, error, "", attempt, type);
    return;
  }

  // Count operations on the current durable state page.
  const ops = event.payload?.InitialExecutionState?.Operations;
  const count = Array.isArray(ops) ? ops.length : 0;
  ric.respond(id, Buffer.from(String(count)), "application/json", attempt);
}

once().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
