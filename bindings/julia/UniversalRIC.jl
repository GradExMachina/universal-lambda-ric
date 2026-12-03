module UniversalRIC
const lib = joinpath(@__DIR__, "../../dist/libfadews_ric_ffi.so")
const PtrC = Ptr{Cvoid}
check(n) = n == 0 || error("Runtime API error $n")
mutable struct Client
    p::PtrC
    function Client(addr=ENV["AWS_LAMBDA_RUNTIME_API"])
        pool = ccall((:ric_init,lib), PtrC,(Cstring,Cstring),addr,"julia")
        pool == C_NULL && error("invalid endpoint")
        p = ccall((:ric_acquire,lib), PtrC,(PtrC,),pool)
        ccall((:ric_free,lib), Cvoid,(PtrC,),pool)
        finalizer(close,new(p))
    end
end
mutable struct Stream
    p::PtrC
end
Base.cconvert(::Type{PtrC}, h::Union{Client, Stream}) = h
function Base.unsafe_convert(::Type{PtrC}, h::Union{Client, Stream})
    h.p == C_NULL && error("closed handle")
    h.p
end
function Base.close(c::Client)
    c.p != C_NULL && ccall((:ric_release,lib), Cvoid,(PtrC,PtrC,UInt8),C_NULL,c.p,0)
    c.p = C_NULL
end
function Base.close(s::Stream)
    s.p != C_NULL && ccall((:ric_stream_abort,lib), Cvoid,(PtrC,),s.p)
    s.p = C_NULL
end
function poll(c::Client)
    check(ccall((:ric_poll,lib),Cint,(PtrC,),c))
    function view(i)
        GC.@preserve c begin
            n=Ref{Csize_t}()
            p=ccall((:ric_view,lib),Ptr{UInt8},(PtrC,Cint,Ref{Csize_t}),c,i,n)
            return n[] == 0 ? "" : unsafe_string(p,n[])
        end
    end
    # Julia strings also preserve arbitrary byte sequences.
    (; body=view(-1),deadline=view(0),id=view(1),trace=view(2),arn=view(3),
       context=view(4),identity=view(5),tenant=view(6),type=view(7),inv=view(8))
end
function post(c::Client,e,b::Union{String,Vector{UInt8}},type="application/json"; kind=nothing,trace="")
    check(ccall((:ric_post,lib),Cint,(PtrC,Cstring,Ptr{UInt8},Csize_t,Cstring,Cstring,Cstring,Cstring),
        c,e.id,b,sizeof(b),type,e.inv,isnothing(kind) ? C_NULL : trace,something(kind,C_NULL)))
end
restore(c::Client)=check(ccall((:ric_restore_next,lib),Cint,(PtrC,),c))
function lifecycle(c::Client,restore::Bool,kind,body::String)
    check(ccall((:ric_lifecycle_error,lib),Cint,(PtrC,UInt8,Cstring,Ptr{UInt8},Csize_t),
        c,restore,kind,body,sizeof(body)))
end
function snapstart(c::Client,before,after)
    get(ENV,"AWS_LAMBDA_INITIALIZATION_TYPE","")=="snap-start" || return
    try
        before()
    catch
        lifecycle(c,false,"Runtime.BeforeSnapshotError","{\"errorMessage\":\"Before snapshot failed\"}")
        rethrow()
    end
    restore(c)
    try
        seed=open(f->read(f,32),"/dev/urandom")
        length(seed)==32 || error("short entropy read")
        after(seed)
    catch
        lifecycle(c,true,"Runtime.AfterRestoreError","{\"errorMessage\":\"After restore failed\"}")
        rethrow()
    end
end
function stream(c::Client,e,type)
    out=Ref{PtrC}()
    check(ccall((:ric_stream_open,lib),Cint,(PtrC,Cstring,Cstring,Cstring,Ref{PtrC}),c,e.id,type,e.inv,out))
    finalizer(close,Stream(out[]))
end
function chunk(s::Stream,b::Union{String,Vector{UInt8}})
    check(ccall((:ric_stream_write,lib),Cint,(PtrC,Ptr{UInt8},Csize_t),s,b,sizeof(b)))
end
function finish(s::Stream,kind=nothing,body::String="")
    status=ccall((:ric_stream_finish,lib),Cint,(PtrC,Cstring,Ptr{UInt8},Csize_t),
        s,something(kind,C_NULL),body,sizeof(body))
    s.p=C_NULL
    check(status)
end
end
