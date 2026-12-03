import assert from "node:assert/strict";

let state;
export async function beforeSnapshot() {
  assert.equal(state, undefined);
  state = "paused";
}

export async function afterRestore(seed) {
  assert.equal(state, "paused");
  assert.equal(seed.length, 32);
  state = seed.toString("hex");
}

// Expose the test value only in this mock handler.
export async function handler() {
  return state;
}
