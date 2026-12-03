import { SqsEvent, SqsMessage, SqsMessageAttribute } from "../../../dist/objects/sqs.cjs";

const event = SqsEvent.parse(Buffer.from('{"Records":[{}]}'));
const message: SqsMessage = event.records[0];
const attr: SqsMessageAttribute | undefined = message.messageAttributes.get("probe");
const bytes: Buffer | null | undefined = attr?.binaryValue;
// @ts-expect-error body can be absent
const body: string = message.body;
// @ts-expect-error model uses decoded fields, not wire names
event.Records;
