import { LambdaEvent, parseEvent } from "../generated/ric";
const e: LambdaEvent<unknown> = parseEvent(new Uint8Array(), new Uint8Array());
const pool: string | undefined = e.context.identity?.identityPoolId;
const attempt: string | null = e.context.invocation_id;
