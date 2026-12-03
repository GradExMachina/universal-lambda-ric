include("bindings/julia/UniversalRIC.jl")
import .UniversalRIC as RIC
import JSON

module Application end

error_json(err) = JSON.json(Dict("errorType" => string(typeof(err)),
                                 "errorMessage" => sprint(showerror, err)))
client = RIC.Client()
handler = try
    file, name = split(only(ARGS), "::")
    Base.include(Application, abspath(file))
    getfield(Application, Symbol(name))
catch err
    RIC.lifecycle(client, false, "Julia.InitError", error_json(err))
    rethrow()
end
if isdefined(Application, :before_snapshot) || isdefined(Application, :after_restore)
    RIC.snapstart(client, () -> Application.before_snapshot(), seed -> Application.after_restore(seed))
end
while true
    e = RIC.poll(client)
    ENV["_X_AMZN_TRACE_ID"] = e.trace
    response = try
        event = JSON.parse(e.body)
        ctx = (; aws_request_id=e.id, invoked_function_arn=e.arn, deadline_ms=parse(Int, e.deadline),
               trace_id=e.trace, tenant_id=e.tenant, client_context=e.context, identity=e.identity)
        JSON.json(applicable(handler, event, ctx) ? handler(event, ctx) : handler(event))
    catch err
        RIC.post(client, e, error_json(err); kind="Julia.Error")
        continue
    end
    RIC.post(client, e, response)
end
