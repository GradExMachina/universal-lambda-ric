using Fadews;

using var client = new Client(Environment.GetEnvironmentVariable("AWS_LAMBDA_RUNTIME_API")!, "dotnet");
if (Environment.GetEnvironmentVariable("SNAP_TEST") is string mode)
{
    try
    {
        client.SnapStart(() => {
            Console.WriteLine("before");
            if (mode == "before") throw new Exception(mode);
        }, seed => {
            if (seed.Length != 32) throw new Exception();
            Console.WriteLine("after " + Convert.ToHexString(seed, 0, 8));
            if (mode == "after") throw new Exception(mode);
        });
        Console.WriteLine("ready");
    }
    catch (Exception) { Environment.ExitCode = 1; }
    return;
}
byte[] json = "{}"u8.ToArray();
client.InitError("Init", json);
client.RestoreNext();
client.RestoreError("Restore", json);
using var ack = Console.OpenStandardInput();
for (int i = 1; i <= 4; i++)
{
    var e = client.Poll();
    if (e.Tenant != "tenant" || e.Deadline != "1900000000000") throw new Exception();
    if (e.Trace != "trace-123") throw new Exception("Trace");
    if (e.Arn != "arn:example") throw new Exception("Arn");
    if (e.Context != "context") throw new Exception("Context");
    if (e.Identity != "identity") throw new Exception("Identity");
    if (i == 1) client.Respond(e, e.Body, e.ContentType);
    else if (i == 2) client.InvocationError(e, json, "Handler", "trace");
    else
    {
        using var s = client.Stream(e, e.ContentType);
        s.Write("first"u8.ToArray());
        if (ack.ReadByte() != 'y') throw new Exception();
        if (i == 3)
        {
            s.Write([]);
            for (int j = 0; j < 4; j++) s.Write(e.Body);
            s.Finish();
        }
        else s.Fail("Midstream", json);
        try { s.Write([]); throw new Exception("Closed stream accepted data"); }
        catch (ObjectDisposedException) { }
    }
}
