const assert = require("node:assert/strict");
const {SqsEvent, SqsMessage, SqsMessageAttribute, SqsBatchResponse, BatchItemFailure} =
  require("../../../dist/objects/sqs.cjs");

const event = SqsEvent.parse(Buffer.from(process.env.SAMPLE));
const [msg, empty] = event.records;
const attr = msg.messageAttributes.get("probe");
assert(event instanceof SqsEvent);
assert(msg instanceof SqsMessage);
assert(attr instanceof SqsMessageAttribute);
assert.equal(msg.messageId, "");
assert.equal(msg.body, "café");
assert.equal(msg.attributes.get("__proto__"), "42");
assert.equal(msg.eventSourceArn, "arn:example");
assert(!Object.hasOwn(msg, "extra"));
assert.equal(empty.body, null);
assert.equal(empty.attributes.size, 0);
assert.deepEqual(attr.binaryValue, Buffer.from([0,255]));
assert.deepEqual(attr.binaryListValues, [Buffer.from([0])]);
assert.deepEqual(attr.stringListValues, ["a", "b"]);
assert.equal(SqsMessage.parse(Buffer.from('{"body":"a\\u0000b"}')).body, "a\0b");
const response = SqsBatchResponse.parse(Buffer.from('{"batchItemFailures":[{"itemIdentifier":"r"}]}'));
assert(response.batchItemFailures[0] instanceof BatchItemFailure);
assert.equal(response.batchItemFailures[0].itemIdentifier, "r");
for (const input of ["", "{}", '{"Records":[1]}', '{"Records":[]} bad'])
  assert.throws(() => SqsEvent.parse(Buffer.from(input)), TypeError);
assert.throws(() => SqsEvent.parse({Records: []}), TypeError);
assert.throws(() => SqsMessageAttribute.parse(Buffer.from('{"binaryValue":"?"}')), TypeError);
assert.throws(() => BatchItemFailure.parse(Buffer.from("{}")), TypeError);
