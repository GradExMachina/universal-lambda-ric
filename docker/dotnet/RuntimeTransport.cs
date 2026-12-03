using System.Net;
using System.Net.Http;

namespace Fadews;

// Only for LambdaBootstrap's Runtime API HttpClient. No HTTP proxy or
// network listener. Retain the AWS serializer, context and hook registry.
public sealed class RuntimeTransport : HttpMessageHandler
{
    readonly Client client;
    Event? pending;
    const string Root = "/2018-06-01/runtime/";

    public RuntimeTransport()
    {
        if (int.TryParse(Environment.GetEnvironmentVariable("AWS_LAMBDA_MAX_CONCURRENCY"), out var n) && n > 1)
            throw new NotSupportedException("Single-worker transport");
        client = new Client(Environment.GetEnvironmentVariable("AWS_LAMBDA_RUNTIME_API")!, "fadews-dotnet/0.1");
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        string path = req.RequestUri!.AbsolutePath;
        if (req.Method == HttpMethod.Get && path == Root + "restore/next")
        {
            client.RestoreNext();
            return new(HttpStatusCode.OK);
        }
        if (req.Method == HttpMethod.Get && path == Root + "invocation/next")
        {
            // The serial AWS loop can complete a stream on its own raw socket,
            // bypassing SendAsync for the POST. Refresh metadata on every poll.
            var e = client.Poll();
            pending = e with { Body = [] };
            var result = new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(e.Body) };
            void Add(string name, string value)
            {
                if (value.Length != 0) result.Headers.Add("Lambda-Runtime-" + name, value);
            }
            Add("Aws-Request-Id", e.RequestId);
            Add("Invocation-Id", e.InvocationId);
            Add("Deadline-Ms", e.Deadline);
            Add("Trace-Id", e.Trace);
            Add("Invoked-Function-Arn", e.Arn);
            Add("Aws-Tenant-Id", e.Tenant);
            Add("Client-Context", e.Context);
            Add("Cognito-Identity", e.Identity);
            if (e.ContentType.Length > 0) result.Content.Headers.Add("Content-Type", e.ContentType);
            return result;
        }
        if (req.Method != HttpMethod.Post) throw new NotSupportedException(path);
        string Header(string key) => req.Headers.TryGetValues("Lambda-Runtime-" + key, out var values)
            ? values.Single() : "";
        if (Header("Function-Response-Mode") == "streaming")
            throw new NotSupportedException("This bootstrap expects buffered replies");
        var kind = Header("Function-Error-Type");
        var body = req.Content == null ? Array.Empty<byte>() : await req.Content.ReadAsByteArrayAsync(ct);
        if (path == Root + "init/error") client.InitError(kind, body);
        else if (path == Root + "restore/error") client.RestoreError(kind, body);
        else
        {
            var e = pending ?? throw new InvalidOperationException("Missing poll");
            string prefix = Root + "invocation/" + e.RequestId;
            if (path == prefix + "/error")
                client.InvocationError(e, body, kind, Header("Function-Xray-Error-Cause"));
            else if (path == prefix + "/response")
                client.Respond(e, body, req.Content?.Headers.ContentType?.ToString() ?? "application/json");
            else throw new NotSupportedException(path);
            pending = null;
        }
        return new(HttpStatusCode.Accepted) { Content = new StringContent("{\"status\":\"OK\"}") };
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) client.Dispose();
        base.Dispose(disposing);
    }
}
