include("../../bindings/julia/UniversalRIC.jl")
import .UniversalRIC as R
using JSON

function run(c)
    if haskey(ENV,"SNAP_TEST")
        test=ENV["SNAP_TEST"]
        R.snapstart(c, () -> begin
            println("before")
            test=="before" && error("before")
        end, seed -> begin
            @assert length(seed)==32
            println("after ",bytes2hex(seed[1:8]))
            test=="after" && error("after")
        end)
        println("ready")
    elseif !isempty(ARGS) && ARGS[1]=="binary"
        chunks=parse(Int,ARGS[3])
        for i in 1:parse(Int,ARGS[2])
            e=R.poll(c)
            if chunks==0
                R.post(c,e,e.body,e.type)
            else
                s=R.stream(c,e,e.type)
                for j in 1:chunks
                    R.chunk(s,e.body)
                end
                R.finish(s)
            end
        end
    elseif !isempty(ARGS)
        for i in 1:parse(Int,ARGS[2])
            e=R.poll(c)
            ops=JSON.parse(e.body)["InitialExecutionState"]["Operations"]
            sum=length(ops)
            for op in ops
                if haskey(op,"StepDetails")
                    sum+=ncodeunits(op["StepDetails"]["Result"])
                end
            end
            R.post(c,e,string(sum))
        end
    else
        R.lifecycle(c,false,"Init","{}")
        R.restore(c)
        R.lifecycle(c,true,"Restore","{}")
        for i in 1:4
            e=R.poll(c)
            @assert (e.tenant,e.trace,e.arn,e.context,e.identity,e.deadline)==("tenant","trace-123","arn:example","context","identity","1900000000000")
            if i==1
                R.post(c,e,e.body,e.type)
            elseif i==2
                R.post(c,e,"{}";kind="Handler",trace="trace")
            else
                s=R.stream(c,e,e.type)
                R.chunk(s,"first")
                @assert read(stdin,UInt8)==UInt8('y')
                if i==3
                    R.chunk(s,"")
                    for _ in 1:4
                        R.chunk(s,e.body)
                    end
                    R.finish(s)
                else
                    R.finish(s,"Midstream","{}")
                end
            end
        end
    end
end

c=R.Client()
try
    run(c)
finally
    close(c)
end
