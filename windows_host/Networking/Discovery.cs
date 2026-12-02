using System.Runtime.InteropServices;

namespace DeskControl;

internal sealed class Discovery : IDisposable
{
    private const uint Pending = 9506;
    private static readonly Completion FreeInstance = (_, _, value) =>
    {
        if (value != 0) DnsServiceFreeInstance(value);
    };
    private readonly Request request;

    public Discovery(string pin, int port)
    {
        var host = Environment.MachineName.ToLowerInvariant().TrimEnd('.');
        var instance = DnsServiceConstructInstance($"DeskControl-{pin[..12]}._deskcontrol._tcp.local",
            $"{host}.local", 0, 0, (ushort)port, 0, 0, 0, 0, 0);
        if (instance == 0) return;
        var parameters = new Request
        {
            Version = 1, Instance = instance, Callback = Marshal.GetFunctionPointerForDelegate(FreeInstance)
        };
        var status = DnsServiceRegister(ref parameters, 0);
        if (status is Pending or 0) request = parameters;
        else DnsServiceFreeInstance(instance);
    }

    public void Dispose()
    {
        if (request.Instance == 0) return;
        var parameters = request;
        DnsServiceDeRegister(ref parameters, 0);
        DnsServiceFreeInstance(request.Instance);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Request
    {
        public uint Version, InterfaceIndex;
        public nint Instance, Callback, Context, Credentials;
        public int UnicastEnabled;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate void Completion(uint status, nint context, nint instance);
    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern nint DnsServiceConstructInstance(string service, string host, nint ipv4, nint ipv6,
        ushort port, ushort priority, ushort weight, uint propertyCount, nint keys, nint values);
    [DllImport("dnsapi.dll", ExactSpelling = true)] private static extern uint DnsServiceRegister(ref Request request, nint cancel);
    [DllImport("dnsapi.dll", ExactSpelling = true)] private static extern uint DnsServiceDeRegister(ref Request request, nint cancel);
    [DllImport("dnsapi.dll", ExactSpelling = true)] private static extern void DnsServiceFreeInstance(nint instance);
}
