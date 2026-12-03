using System.Runtime.InteropServices;
using System.Text;

namespace Fadews;

public static class AwsEvents
{
    [DllImport("universal_ric_events", EntryPoint = "ric_event_check")]
    private static extern int CheckBytes(byte[] name, nuint nameLength, byte[] payload, nuint length);

    public static int Check(string model, byte[] payload)
    {
        var name = Encoding.UTF8.GetBytes(model);
        return CheckBytes(name, (nuint)name.Length, payload, (nuint)payload.Length);
    }
}
