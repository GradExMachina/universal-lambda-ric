include("../generated/Model.jl")
using JSON
event = LambdaModel.LambdaEvent(JSON.parsefile("json/tests/event.json"))
@assert event.context.identity.identityPoolId == "pool"
@assert event.context.deadline == 1900000000000
@assert isnothing(event.context.xray_trace_id)
@assert event.payload == [1, 2, 3]
