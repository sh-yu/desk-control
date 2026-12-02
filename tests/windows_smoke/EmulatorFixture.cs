using System.Net;
using System.Text.Json;
using DeskControl;

internal static class EmulatorFixture
{
    public static async Task Run(string pairFile, string data)
    {
        using var lifetime = new CancellationTokenSource(TimeSpan.FromMinutes(7));
        var identity = new Identity(data);
        using var certificate = identity.Certificate;
        var bridge = new ExtensionBridge();
        var server = new ControlServer(identity, new Music(bridge), new AudioControl(), new ActionCatalog(data), 0,
            (name, _) => Task.FromResult<Access?>(name == "Desk QA" ? Access.Standard : null), IPAddress.Loopback);
        await using var app = await server.Start(lifetime.Token);
        try
        {
            var port = new Uri(app.Urls.Single()).Port;
            void IssuePairing() => File.WriteAllText(pairFile, JsonSerializer.Serialize(new
            {
                port,
                code = "deskcontrol:" + Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(new
                    { host = "127.0.0.1", port, pin = identity.Pin, code = identity.OpenPairing() }))
            }));
            IssuePairing();
            Console.WriteLine($"Android emulator fixture listening on loopback port {port}.");
            using var renew = new PeriodicTimer(TimeSpan.FromSeconds(100));
            try
            {
                while (await renew.WaitForNextTickAsync(lifetime.Token)) IssuePairing();
            }
            catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        }
        finally
        {
            File.Delete(pairFile);
            await app.StopAsync(CancellationToken.None);
        }
    }
}
