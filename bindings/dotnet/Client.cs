// SPDX-License-Identifier: Apache-2.0
using System.Runtime.InteropServices;
using static Fadews.Native;

namespace Fadews;

internal static class Native
{
    const string Lib = "fadews_ric_ffi";
    // Linux uses UTF-8 for these C strings and one byte for C bool.
    [DllImport(Lib)] internal static extern nint ric_init(string endpoint, string agent);
    [DllImport(Lib)] internal static extern void ric_free(nint pool);
    [DllImport(Lib)] internal static extern nint ric_acquire(nint pool);
    [DllImport(Lib)] internal static extern void ric_release(nint pool, nint session, byte keep);
    [DllImport(Lib)] internal static extern int ric_poll(Handle session);
    [DllImport(Lib)] internal static extern nint ric_view(Handle session, int field, out nuint length);
    [DllImport(Lib)] internal static extern int ric_post(Handle session, string id, byte[] body,
        nuint length, string contentType, string invocation, string? trace, string? kind);
    [DllImport(Lib)] internal static extern int ric_restore_next(Handle session);
    [DllImport(Lib)] internal static extern int ric_lifecycle_error(Handle session, byte restore,
        string kind, byte[] body, nuint length);
    [DllImport(Lib)] internal static extern int ric_stream_open(Handle session, string id,
        string contentType, string invocation, out nint stream);
    [DllImport(Lib)] internal static extern int ric_stream_write(Handle stream, byte[] body, nuint length);
    [DllImport(Lib)] internal static extern int ric_stream_finish(Handle stream, string? kind,
        byte[]? body, nuint length);
    [DllImport(Lib)] internal static extern void ric_stream_abort(nint stream);

    internal static string Text(string s)
    {
        ArgumentNullException.ThrowIfNull(s);
        if (s.Contains('\0')) throw new ArgumentException("NUL in text");
        return s;
    }

    internal static void Check(int code)
    {
        if (code != 0) throw new IOException($"Runtime API error {code}");
    }

    internal sealed class Handle : SafeHandle
    {
        readonly bool stream;
        internal Handle(nint ptr, bool stream) : base(0, true)
        {
            this.stream = stream;
            SetHandle(ptr);
        }
        public override bool IsInvalid => handle == 0;
        protected override bool ReleaseHandle()
        {
            if (stream) ric_stream_abort(handle);
            else ric_release(0, handle, 0);
            return true;
        }
    }
}

public sealed record Event(byte[] Body, string Deadline, string RequestId, string Trace,
    string Arn, string Context, string Identity, string Tenant, string ContentType, string InvocationId);

public sealed class Client : IDisposable
{
    readonly Handle session;
    public Client(string endpoint, string agent)
    {
        nint pool = ric_init(Text(endpoint), Text(agent));
        if (pool == 0) throw new ArgumentException("Invalid endpoint or agent");
        try { session = new Handle(ric_acquire(pool), false); }
        finally { ric_free(pool); }
    }

    public Event Poll()
    {
        lock (session)
        {
            Check(ric_poll(session));
            nint ptr = ric_view(session, -1, out nuint length);
            byte[] body = new byte[checked((int)length)];
            if (length != 0) Marshal.Copy(ptr, body, 0, body.Length);
            string Field(int n)
            {
                nint p = ric_view(session, n, out nuint len);
                return len == 0 ? "" : Marshal.PtrToStringUTF8(p, checked((int)len));
            }
            return new Event(body, Field(0), Field(1), Field(2), Field(3), Field(4),
                Field(5), Field(6), Field(7), Field(8));
        }
    }

    public void Respond(Event e, byte[] body, string contentType = "application/json")
    {
        lock (session) Check(ric_post(session, Text(e.RequestId), body, (nuint)body.Length,
            Text(contentType), Text(e.InvocationId), null, null));
    }
    public void InvocationError(Event e, byte[] json, string kind, string trace = "")
    {
        lock (session) Check(ric_post(session, Text(e.RequestId), json, (nuint)json.Length,
            "application/json", Text(e.InvocationId), Text(trace), Text(kind)));
    }
    public void SnapStart(Action before, Action<byte[]> after)
    {
        if (Environment.GetEnvironmentVariable("AWS_LAMBDA_INITIALIZATION_TYPE") != "snap-start") return;
        try { before(); }
        catch {
            InitError("Runtime.BeforeSnapshotError", """{"errorMessage":"Before snapshot failed"}"""u8.ToArray());
            throw;
        }
        RestoreNext();
        try {
            byte[] seed = new byte[32];
            using (var f = File.OpenRead("/dev/urandom")) f.ReadExactly(seed);
            after(seed);
        }
        catch {
            RestoreError("Runtime.AfterRestoreError", """{"errorMessage":"After restore failed"}"""u8.ToArray());
            throw;
        }
    }
    public void RestoreNext()
    {
        lock (session) Check(ric_restore_next(session));
    }
    public void InitError(string kind, byte[] json) => Lifecycle(0, kind, json);
    public void RestoreError(string kind, byte[] json) => Lifecycle(1, kind, json);
    void Lifecycle(byte restore, string kind, byte[] json)
    {
        lock (session) Check(ric_lifecycle_error(session, restore, Text(kind), json, (nuint)json.Length));
    }
    public ResponseStream Stream(Event e, string contentType)
    {
        lock (session)
        {
            Check(ric_stream_open(session, Text(e.RequestId), Text(contentType), Text(e.InvocationId), out nint p));
            return new ResponseStream(p);
        }
    }
    public void Dispose()
    {
        lock (session) session.Dispose();
    }
}

public sealed class ResponseStream : IDisposable
{
    readonly Handle stream;
    internal ResponseStream(nint p) => stream = new Handle(p, true);
    public void Write(byte[] data)
    {
        lock (stream) Check(ric_stream_write(stream, data, (nuint)data.Length));
    }
    public void Finish() => Complete(null, null);
    public void Fail(string kind, byte[] json) => Complete(Text(kind), json);
    void Complete(string? kind, byte[]? json)
    {
        lock (stream)
        {
            int code = ric_stream_finish(stream, kind, json, (nuint)(json?.Length ?? 0));
            // Finish consumes the handle even if the acknowledgement failed.
            stream.SetHandleAsInvalid();
            Check(code);
        }
    }
    public void Dispose()
    {
        lock (stream) stream.Dispose();
    }
}
