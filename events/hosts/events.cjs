// SPDX-License-Identifier: Apache-2.0
const native = require("../../dist/events/check.node");
function validate(model, payload) {
  if (typeof model !== "string" || !Buffer.isBuffer(payload))
    throw new TypeError("expected a model path and payload Buffer");
  const status = native.check(Buffer.from(model), payload);
  if (status === 1) throw new RangeError("unknown or unbuilt event model");
  if (status === 2) throw new TypeError("invalid event payload");
  if (status !== 0) throw new Error("event model check failed");
}
function parseEvent(model, payload, context) {
  validate(model, payload);
  return require("../../dist/json/rapid-client.node").parseEvent(payload, context);
}
module.exports = {validate, parseEvent};
