import Foundation

@main struct Probe {
  static func main() {
    do { try run() } catch {
      fputs("Swift client failed: \(error)\n", stderr)
      exit(1)
    }
  }
  static func run() throws {
    let env = ProcessInfo.processInfo.environment
    let c = try RuntimeClient(env["AWS_LAMBDA_RUNTIME_API"]!)
    if let test = env["SNAP_TEST"] {
      try c.snapstart(
        before: {
          print("before")
          if test == "before" { throw APIError(status: -1) }
        },
        after: { seed in
          precondition(seed.count == 32)
          print("after", Array(seed.prefix(8)))
          if test == "after" { throw APIError(status: -1) }
        })
      print("ready")
      return
    }
    if CommandLine.arguments.dropFirst().first == "binary" {
      let chunks = Int(CommandLine.arguments[3])!
      for _ in 0..<Int(CommandLine.arguments[2])! {
        let e = try c.poll()
        if chunks == 0 {
          try c.respond(e, e.body, e.contentType)
        } else {
          let stream = try c.stream(e, e.contentType)
          for _ in 0..<chunks { try stream.write(e.body) }
          try stream.finish()
        }
      }
      return
    }
    if CommandLine.arguments.count > 1 {
      let decoder = JSONDecoder()
      for _ in 0..<Int(CommandLine.arguments[2])! {
        let event = try c.poll()
        let result = try decoder.decode(Replay.self, from: event.body)
        try c.respond(event, Data(String(result.total).utf8))
      }
      return
    }
    let doc = try Data(contentsOf: URL(fileURLWithPath: "json/tests/event.json"))
    let model = try JSONDecoder().decode(LambdaEvent<[Int]>.self, from: doc)
    precondition(model.context.identity?.identityPoolId == "pool" && model.payload == [1, 2, 3])
    let msg = Data("{}".utf8)
    try c.lifecycleError(restore: false, "Init", msg)
    try c.restoreNext()
    try c.lifecycleError(restore: true, "Restore", msg)
    for i in 1...4 {
      let e = try c.poll()
      precondition(
        [e.tenant, e.trace, e.arn, e.context, e.identity, e.deadline] == [
          "tenant", "trace-123", "arn:example", "context", "identity", "1900000000000",
        ])
      if i == 1 {
        try c.respond(e, e.body, e.contentType)
      } else if i == 2 {
        try c.invocationError(e, "Handler", msg, "trace")
      } else {
        let s = try c.stream(e, e.contentType)
        try s.write(Data("first".utf8))
        precondition(FileHandle.standardInput.readData(ofLength: 1) == Data("y".utf8))
        if i == 3 {
          try s.write(Data())
          for _ in 1...4 { try s.write(e.body) }
          try s.finish()
        } else {
          try s.fail("Midstream", msg)
        }
      }
    }
  }
}
