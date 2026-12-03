using Fadews;

using var c = new Client(Environment.GetEnvironmentVariable("AWS_LAMBDA_RUNTIME_API")!, "dotnet");
int n = int.Parse(args[0]), chunks = int.Parse(args[1]);
for (int i = 0; i < n; ++i)
{
    var e = c.Poll();
    if (chunks == 0) c.Respond(e, e.Body, e.ContentType);
    else
    {
        using var s = c.Stream(e, e.ContentType);
        for (int j = 0; j < chunks; ++j) s.Write(e.Body);
        s.Finish();
    }
}
