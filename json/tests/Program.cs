using Fadews.Model;
using System.Text.Json;

var e = JsonSerializer.Deserialize<LambdaEvent<int[]>>(File.ReadAllText("json/tests/event.json"))!;
if (e.Context.Identity!.IdentityPoolId != "pool" || e.Context.InvocationId != "attempt" ||
    e.Context.ClientContext!.Custom["hello"] != "world" || !e.Payload.SequenceEqual(new[]{1,2,3}))
    throw new Exception("Model mismatch");
