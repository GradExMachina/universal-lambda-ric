function handler(event, context)
    event["value"] == "fail" && error("fixture failure")
    Dict("id" => context.aws_request_id, "n" => length(event["value"]))
end

before_snapshot() = (global paused = true)
after_restore(seed) = @assert paused && length(seed) == 32
