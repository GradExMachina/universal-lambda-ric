// The same application exports run in both images and both JSON modes.
export async function handler(event, context) {
  if (event?.fail) throw new Error("example failure");
  return {
    value: event?.large ? event.large.length : event,
    requests: context.awsRequestId,
    remaining: context.getRemainingTimeInMillis() > 0,
    tenant: context.tenantId,
    client: context.clientContext,
  };
}

export const stream = awslambda.streamifyResponse(async (_event, writer) => {
  writer.setContentType("application/octet-stream");
  writer.write("first");
  // The test server acknowledges only after seeing the first chunk.
  await fetch("http://" + process.env.AWS_LAMBDA_RUNTIME_API + "/first");
  writer.end(Buffer.alloc(8 * 1024 * 1024, 97));
});
