import AWSLambdaRuntime

let runtime = LambdaRuntime { (event: Replay, context: LambdaContext) in event.total }
try await runtime.run()
