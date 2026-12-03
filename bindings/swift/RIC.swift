import Foundation
import RicNative

public struct APIError: Error { public let status: Int32 }
private func check(_ code: Int32) throws {
  if code != 0 { throw APIError(status: code) }
}
private func text(_ s: String) throws -> String {
  if s.utf8.contains(0) { throw APIError(status: -2) }
  return s
}
private func bytes<T>(_ data: Data, _ f: (UnsafePointer<CChar>?, Int) throws -> T) rethrows -> T {
  try data.withUnsafeBytes { b in
    try f(b.bindMemory(to: CChar.self).baseAddress, b.count)
  }
}

public struct Invocation {
  public let body: Data
  public let deadline, requestID, trace, arn, context, identity, tenant, contentType,
    invocationID: String
}

// Handles are serial and intentionally not Sendable.
public final class RuntimeClient {
  private let p: OpaquePointer
  public init(_ endpoint: String) throws {
    guard let pool = ric_init(try text(endpoint), "swift") else { throw APIError(status: -2) }
    defer { ric_free(pool) }
    p = ric_acquire(pool)!
  }
  deinit { ric_release(nil, p, false) }
  public func poll() throws -> Invocation {
    try check(ric_poll(p))
    func view(_ i: Int32) -> Data {
      var n = 0
      let ptr = ric_view(p, i, &n)
      return n == 0 ? Data() : Data(bytes: ptr!, count: n)
    }
    func field(_ i: Int32) -> String { String(decoding: view(i), as: UTF8.self) }
    return Invocation(
      body: view(-1), deadline: field(0), requestID: field(1), trace: field(2),
      arn: field(3), context: field(4), identity: field(5), tenant: field(6),
      contentType: field(7), invocationID: field(8))
  }
  public func respond(_ e: Invocation, _ data: Data, _ type: String = "application/json") throws {
    try bytes(data) {
      try check(ric_post(p, e.requestID, $0, $1, text(type), e.invocationID, nil, nil))
    }
  }
  public func invocationError(_ e: Invocation, _ kind: String, _ body: Data, _ trace: String = "")
    throws
  {
    try bytes(body) {
      try check(
        ric_post(
          p, e.requestID, $0, $1, "application/json", e.invocationID, text(trace), text(kind)))
    }
  }
  public func lifecycleError(restore: Bool, _ kind: String, _ body: Data) throws {
    try bytes(body) { try check(ric_lifecycle_error(p, restore, text(kind), $0, $1)) }
  }
  public func restoreNext() throws { try check(ric_restore_next(p)) }
  public func snapstart(before: () throws -> Void, after: (Data) throws -> Void) throws {
    guard ProcessInfo.processInfo.environment["AWS_LAMBDA_INITIALIZATION_TYPE"] == "snap-start"
    else { return }
    do { try before() } catch {
      try lifecycleError(
        restore: false, "Runtime.BeforeSnapshotError",
        Data(#"{"errorMessage":"Before snapshot failed"}"#.utf8))
      throw error
    }
    try restoreNext()
    do {
      let f = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/urandom"))
      defer { try? f.close() }
      guard let seed = try f.read(upToCount: 32), seed.count == 32 else {
        throw APIError(status: -1)
      }
      try after(seed)
    } catch {
      try lifecycleError(
        restore: true, "Runtime.AfterRestoreError",
        Data(#"{"errorMessage":"After restore failed"}"#.utf8))
      throw error
    }
  }
  public func stream(_ e: Invocation, _ type: String) throws -> ResponseStream {
    var out: OpaquePointer?
    try check(ric_stream_open(p, e.requestID, text(type), e.invocationID, &out))
    return ResponseStream(out!)
  }
}

public final class ResponseStream {
  private var ptr: OpaquePointer?
  fileprivate init(_ p: OpaquePointer) { ptr = p }
  deinit { abort() }
  public func abort() {
    if let p = ptr {
      ptr = nil
      ric_stream_abort(p)
    }
  }
  public func write(_ d: Data) throws {
    guard let p = ptr else { throw APIError(status: -4) }
    try bytes(d) { try check(ric_stream_write(p, $0, $1)) }
  }
  public func finish() throws {
    guard let p = ptr else { throw APIError(status: -4) }
    ptr = nil
    try check(ric_stream_finish(p, nil, nil, 0))
  }
  public func fail(_ kind: String, _ body: Data) throws {
    let k = try text(kind)
    guard let p = ptr else { throw APIError(status: -4) }
    ptr = nil
    try bytes(body) { try check(ric_stream_finish(p, k, $0, $1)) }
  }
}
