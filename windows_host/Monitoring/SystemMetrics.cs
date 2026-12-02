using System.Net.NetworkInformation;
using System.Runtime.InteropServices;

namespace DeskControl;

internal sealed class SystemMetrics
{
    private readonly object gate = new();
    private (ulong Idle, ulong Total, long Sent, long Received, long At)? previous;
    public object Read()
    {
        lock (gate)
        {
            var memory = new Memory { Length = (uint)Marshal.SizeOf<Memory>() };
            var hasMemory = GlobalMemoryStatusEx(ref memory);
            var hasCpu = GetSystemTimes(out var idle, out var kernel, out var user) != 0;
            var now = Environment.TickCount64;
            long received = 0, sent = 0;
            foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces().Where(a =>
                a.OperationalStatus == OperationalStatus.Up && a.NetworkInterfaceType != NetworkInterfaceType.Loopback))
            {
                try
                {
                    var statistics = adapter.GetIPStatistics();
                    sent += statistics.BytesSent;
                    received += statistics.BytesReceived;
                }
                catch (NetworkInformationException) { }
            }
            var total = kernel + user;
            double? cpu = null, upload = null, download = null;
            if (previous is { } old && now > old.At)
            {
                if (hasCpu && total > old.Total && idle >= old.Idle)
                    cpu = Math.Clamp(1 - (double)(idle - old.Idle) / (total - old.Total), 0, 1);
                upload = Math.Max(0, sent - old.Sent) * 1000d / (now - old.At);
                download = Math.Max(0, received - old.Received) * 1000d / (now - old.At);
            }
            previous = (idle, total, sent, received, now);
            return new { cpu, ram = hasMemory ? (double?)memory.Load / 100 : null, ramTotal = hasMemory ? (ulong?)memory.Total : null,
                upload, download, uptime = now / 1000 };
        }
    }

    [DllImport("kernel32.dll")] private static extern int GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);
    [DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref Memory value);
    [StructLayout(LayoutKind.Sequential)] private struct Memory
    {
        public uint Length, Load;
        public ulong Total, Available, TotalPage, AvailablePage, TotalVirtual, AvailableVirtual, AvailableExtended;
    }
}
