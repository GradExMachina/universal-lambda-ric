// Both Swift clients use the same complete typed simulator envelope.
struct Replay: Decodable, Sendable {
  struct State: Decodable {
    struct Operation: Decodable {
      struct Step: Decodable {
        let Attempt: Int
        let Result: String
      }
      struct Wait: Decodable { let ScheduledEndTimestamp: Int64 }
      struct Execution: Decodable { let InputPayload: String }
      let Id, `Type`, Status: String
      let Name, SubType: String?
      let StartTimestamp: Int64
      let EndTimestamp: Int64?
      let StepDetails: Step?
      let WaitDetails: Wait?
      let ExecutionDetails: Execution?
    }
    let Operations: [Operation]
    let NextMarker: String
  }
  let DurableExecutionArn, CheckpointToken: String
  let InitialExecutionState: State
  let UpdatedOperationIds: [String]
  var total: Int {
    let ops = InitialExecutionState.Operations
    return ops.reduce(ops.count) { $0 + ($1.StepDetails?.Result.utf8.count ?? 0) }
  }
}
