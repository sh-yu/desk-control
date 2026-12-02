using Microsoft.AspNetCore.Builder;

namespace DeskControl;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        if (args.FirstOrDefault()?.StartsWith("chrome-extension://", StringComparison.Ordinal) == true)
        {
            ExtensionBridge.Relay().GetAwaiter().GetResult();
            return;
        }
        ApplicationConfiguration.Initialize();
        using var instance = new Mutex(true, @"Local\DeskControl.Interactive", out var unique);
        if (!unique)
        {
            MessageBox.Show("DESK CONTROL is already running in the system tray.");
            return;
        }
        try
        {
            using var tray = new TrayHost();
            Application.Run(tray);
        }
        catch (Exception)
        {
            MessageBox.Show("DESK CONTROL could not start. Check that TCP port 47831 is free and the local configuration is readable.",
                "DESK CONTROL", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
