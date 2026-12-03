import AWSLambdaRuntime
import Foundation
import NIOCore

private enum AdapterError: Error { case deadline, closed, missingFinish, lateHeaders }

private func makeContext(_ e: Invocation, _ env: [String: String]) throws -> LambdaContext {
  guard let deadline = Int64(e.deadline) else { throw AdapterError.deadline }
  let mobile = e.context.isEmpty ? nil : try JSONDecoder().decode(ClientContext.self, from: Data(e.context.utf8))
  return LambdaContext(
    requestID: e.requestID, traceID: e.trace, tenantID: e.tenant.isEmpty ? nil : e.tenant,
    invokedFunctionARN: e.arn, deadline: .init(millisecondsSinceEpoch: deadline),
    cognitoIdentity: e.identity.isEmpty ? nil : e.identity, clientContext: mobile,
    logGroupName: env["AWS_LAMBDA_LOG_GROUP_NAME"], logStreamName: env["AWS_LAMBDA_LOG_STREAM_NAME"])
}

private func diagnostic(_ error: Error) throws -> Data {
  try JSONEncoder().encode(["errorMessage": String(describing: error),
                            "errorType": String(describing: type(of: error))])
}

func runBuffered<Input: Decodable, Output: Encodable>(
  _ handler: (Input, LambdaContext) async throws -> Output,
  before: () throws -> Void = {}, after: (Data) throws -> Void = { _ in }
) async throws {
  let env = ProcessInfo.processInfo.environment
  let client = try RuntimeClient(env["AWS_LAMBDA_RUNTIME_API"] ?? "")
  let decoder = JSONDecoder()
  let encoder = JSONEncoder()
  try client.snapstart(before: before, after: after)
  while true {
    let e = try client.poll()
    let response: Data
    do {
      let context = try makeContext(e, env)
      let value = try await handler(decoder.decode(Input.self, from: e.body), context)
      response = try encoder.encode(value)
    } catch {
      try client.invocationError(e, "Swift.Error", diagnostic(error))
      continue
    }
    try client.respond(e, response)
  }
}

// Open on the first write. A handler can still fail before committing an HTTP response.
private final class Writer: LambdaResponseStreamWriter {
  let client: RuntimeClient
  let event: Invocation
  var stream: ResponseStream?
  var done = false
  init(_ client: RuntimeClient, _ event: Invocation) {
    self.client = client
    self.event = event
  }

  private func open(_ custom: Bool) throws -> ResponseStream {
    guard !done else { throw AdapterError.closed }
    if let stream {
      guard !custom else { throw AdapterError.lateHeaders }
      return stream
    }
    let type = custom ? "application/vnd.awslambda.http-integration-response" : "application/octet-stream"
    let output = try client.stream(event, type)
    stream = output
    return output
  }

  func write(_ buffer: ByteBuffer, hasCustomHeaders: Bool) async throws {
    try open(hasCustomHeaders).write(Data(buffer.readableBytesView))
  }

  func finish() async throws {
    let output = try open(false)
    done = true
    try output.finish()
  }

  func writeAndFinish(_ buffer: ByteBuffer) async throws {
    try await write(buffer, hasCustomHeaders: false)
    try await finish()
  }
}

func runStreaming<H: StreamingLambdaHandler>(
  _ handler: H, before: () throws -> Void = {}, after: (Data) throws -> Void = { _ in }
) async throws {
  let env = ProcessInfo.processInfo.environment
  let client = try RuntimeClient(env["AWS_LAMBDA_RUNTIME_API"] ?? "")
  var handler = handler
  try client.snapstart(before: before, after: after)
  while true {
    let e = try client.poll()
    let writer = Writer(client, e)
    do {
      try await handler.handle(ByteBuffer(bytes: e.body), responseWriter: writer, context: makeContext(e, env))
      guard writer.done else { throw AdapterError.missingFinish }
    } catch let error as APIError {
      throw error
    } catch {
      if writer.done {
        print("Handler failed after the response finished:", error)
      } else {
        writer.done = true
        if let stream = writer.stream { try stream.fail("Swift.Error", diagnostic(error)) }
        else { try client.invocationError(e, "Swift.Error", diagnostic(error)) }
      }
    }
  }
}
