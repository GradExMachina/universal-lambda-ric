import AWSLambdaRuntime
import Foundation
import NIOCore

struct Input: Decodable { let value: String }
struct Output: Encodable { let id: String; let n: Int }
enum Failure: Error { case fixture }

func handler(_ event: Input, _ context: LambdaContext) async throws -> Output {
  if event.value == "fail" { throw Failure.fixture }
  return Output(id: context.requestID, n: event.value.utf8.count)
}

struct StreamingHandler: StreamingLambdaHandler {
  func handle(_ event: ByteBuffer, responseWriter: some LambdaResponseStreamWriter,
              context: LambdaContext) async throws {
    let input = try JSONDecoder().decode(Input.self, from: Data(event.readableBytesView))
    if input.value == "fail" { throw Failure.fixture }
    let part = ByteBuffer(bytes: Array(repeating: UInt8(97), count: 65536))
    for _ in 0..<128 { try await responseWriter.write(part, hasCustomHeaders: false) }
    try await responseWriter.finish()
  }
}

if CommandLine.arguments.last == "stream" {
  try await runStreaming(StreamingHandler())
} else {
  try await runBuffered(handler)
}
