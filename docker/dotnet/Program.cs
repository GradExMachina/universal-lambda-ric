using Amazon.Lambda.Core;
using Amazon.Lambda.RuntimeSupport;
using Amazon.Lambda.Serialization.SystemTextJson;

using var http = new HttpClient(new Fadews.RuntimeTransport()) { Timeout = Timeout.InfiniteTimeSpan };
using var wrapper = HandlerWrapper.GetHandlerWrapper<Dictionary<string, string>, object>(
    Handler, new DefaultLambdaJsonSerializer());
using var bootstrap = new LambdaBootstrap(http, wrapper);
await bootstrap.RunAsync();

static async Task<object> Handler(Dictionary<string, string> input, ILambdaContext context)
{
    if (input["value"] == "fail") throw new Exception("fixture failure");
    if (input["value"] == "stream")
    {
        using var stream = Amazon.Lambda.Core.ResponseStreaming.LambdaResponseStreamFactory.CreateStream();
        var chunk = new byte[65536];
        Array.Fill(chunk, (byte)'a');
        for (var i = 0; i < 128; i++) await stream.WriteAsync(chunk, CancellationToken.None);
        return new object();
    }
    return new { id = context.AwsRequestId, n = input["value"].Length };
}
