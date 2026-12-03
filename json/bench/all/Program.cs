using Fadews;
using Fadews.Model;
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using Map = System.Collections.Generic.Dictionary<string, object?>;
using Values = System.Collections.Generic.List<object?>;

// Materialize all strings, maps and arrays. A JsonElement could defer
// conversion until after the stopwatch stops.
object? Read(ref Utf8JsonReader r)
{
    switch (r.TokenType)
    {
        case JsonTokenType.StartObject:
            var map = new Map();
            while (r.Read() && r.TokenType != JsonTokenType.EndObject)
            {
                string key = r.GetString()!;
                if (!r.Read()) throw new JsonException();
                map[key] = Read(ref r);
            }
            return map;
        case JsonTokenType.StartArray:
            var list = new Values();
            while (r.Read() && r.TokenType != JsonTokenType.EndArray)
                list.Add(Read(ref r));
            return list;
        case JsonTokenType.True: return true;
        case JsonTokenType.False: return false;
        case JsonTokenType.Null: return null;
        case JsonTokenType.Number:
            if (r.TryGetInt64(out long n)) return n;
            return r.GetDouble();
        case JsonTokenType.String: return r.GetString();
        default: throw new JsonException();
    }
}

object? Parse(ReadOnlySpan<byte> b)
{
    var r = new Utf8JsonReader(b);
    if (!r.Read()) throw new JsonException();
    var value = Read(ref r);
    if (r.Read()) throw new JsonException();
    return value;
}

int Total(object? v)
{
    var state = (Map)((Map)v!)["InitialExecutionState"]!;
    var ops = (Values)state["Operations"]!;
    int n = ops.Count;
    foreach (var op in ops)
        if (((Map)op!).TryGetValue("StepDetails", out var step))
            n += ((string)((Map)step!)["Result"]!).Length;
    return n;
}

string mode = args[0];
int count = int.Parse(args[1]);
if (mode == "replay")
{
#if UPSTREAM
    var c = new Amazon.Lambda.RuntimeSupport.RuntimeApiClient(new HttpClient());
    for (int i = 0; i < count; i++)
    {
        using var e = await c.GetNextInvocationAsync();
        int value;
        if (e.InputStream is MemoryStream m && m.TryGetBuffer(out var bytes))
            value = Total(Parse(bytes.AsSpan()));
        else
        {
            using var buffer = new MemoryStream();
            await e.InputStream.CopyToAsync(buffer);
            value = Total(Parse(buffer.GetBuffer().AsSpan(0, checked((int)buffer.Length))));
        }
        using var reply = new MemoryStream(Encoding.UTF8.GetBytes(value.ToString()));
        await c.SendResponseAsync(e.LambdaContext.AwsRequestId, reply);
    }
#else
    using var c = new Client(Environment.GetEnvironmentVariable("AWS_LAMBDA_RUNTIME_API")!, "dotnet");
    for (int i = 0; i < count; i++)
    {
        var e = c.Poll();
        var value = Total(Parse(e.Body));
        c.Respond(e, Encoding.UTF8.GetBytes(value.ToString()));
    }
#endif
    return;
}

var data = File.ReadAllBytes(args[2]);
var samples = new long[count];
for (int i = 0; i < count; i++)
{
    long start = Stopwatch.GetTimestamp();
    if (mode == "context")
    {
        var e = new LambdaEvent<object?>(Parse("null"u8), JsonSerializer.Deserialize<Context>(data)!);
        samples[i] = Stopwatch.GetTimestamp() - start;
        if (e.Context.Identity!.IdentityPoolId != "pool" || e.Payload != null) throw new Exception();
    }
    else
    {
        var d = Parse(data);
        samples[i] = Stopwatch.GetTimestamp() - start;
        if (mode == "objects")
        {
            if ((long)((Map)((Values)d!)[9999]!)["id"]! != 9999) throw new Exception();
        }
        else if (Total(d) != 41+32*180226) throw new Exception();
    }
}
Console.WriteLine(JsonSerializer.Serialize(samples.Select(t => (long)(t * (1e9/Stopwatch.Frequency)))));
