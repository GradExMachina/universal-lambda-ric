import { parseEvent } from "../../dist/events/events.cjs";
import { Buffer } from "node:buffer";

declare const bytes: Buffer;
const e = parseEvent("sqs::SqsEvent", bytes, bytes);
const body: string | null | undefined = e.payload.Records[0].body;
const arn: string = parseEvent("durable::Invocation", bytes, bytes).payload.DurableExecutionArn;
// @ts-expect-error a misspelled model must not be accepted
parseEvent("sqs::Event", bytes, bytes);
