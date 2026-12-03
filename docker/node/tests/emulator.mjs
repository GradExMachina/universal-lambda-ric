import assert from "node:assert/strict";
import { setTimeout as sleep } from "node:timers/promises";

// The AWS entrypoint starts the Runtime Interface Emulator when no Runtime
// API is configured. Retry only until its HTTP listener starts.
const url = "http://127.0.0.1:8080/2015-03-31/functions/function/invocations";
const signal = AbortSignal.timeout(30000);
while (true) {
  let response;
  try {
    response = await fetch(url, {method: "POST", body: '{"hello":42}', signal});
  } catch (error) {
    if (error.cause?.code !== "ECONNREFUSED") throw error;
    await sleep(100);
    continue;
  }
  assert.equal(response.status, 200);
  const result = await response.json();
  assert.deepEqual(result.value, {hello: 42});
  assert.ok(result.requests);
  console.log("AWS emulator passed with the image entrypoint and CMD");
  break;
}
