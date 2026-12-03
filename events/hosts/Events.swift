import Foundation

// Compile with -import-objc-header include/ric_events.h.
public func checkEvent(_ model: String, _ payload: Data) -> Int32 {
    model.withCString { name in
        payload.withUnsafeBytes { bytes in
            ric_event_check(name, model.utf8.count, bytes.baseAddress, bytes.count)
        }
    }
}
