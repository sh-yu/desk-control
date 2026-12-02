using System.Diagnostics;
using System.Runtime.InteropServices;

namespace DeskControl;

internal static class PowerControl
{
    public static void Execute(string action)
    {
        switch (action)
        {
            case "lock": if (!LockWorkStation()) throw new InvalidOperationException(); break;
            case "display_off":
                SendNotifyMessage((nint)0xffff, 0x0112, (nint)0xf170, (nint)2);
                break;
            case "sleep":
                if (!Application.SetSuspendState(PowerState.Suspend, false, false)) throw new InvalidOperationException();
                break;
            case "shutdown":
            case "restart":
                using (Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "shutdown.exe"),
                    action == "shutdown" ? "/s /t 0" : "/r /t 0") { CreateNoWindow = true, UseShellExecute = false })) { }
                break;
            default: throw new ArgumentException();
        }
    }

    [DllImport("user32.dll")] private static extern bool LockWorkStation();
    [DllImport("user32.dll", EntryPoint = "SendNotifyMessageW")]
    private static extern bool SendNotifyMessage(nint window, uint message, nint wParam, nint lParam);
}
