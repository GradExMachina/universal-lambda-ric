module AwsEvents
const library = joinpath(@__DIR__, "../../dist/events/libuniversal_ric_events.so")

function check(model::String, payload::Union{String, Vector{UInt8}})
    ccall((:ric_event_check, library), Int32, (Ptr{UInt8}, Csize_t, Ptr{UInt8}, Csize_t),
          model, sizeof(model), payload, sizeof(payload))
end
end
