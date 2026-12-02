using System.Buffers.Binary;
using System.IO.Pipes;
using System.Text.Json;
using DeskControl;

internal static class BridgeSmoke
{
    public static async Task Run(CancellationToken external)
    {
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(external);
        var token = lifetime.Token;
        var name = "DeskControl.Smoke." + Guid.NewGuid().ToString("N");
        var bridge = new ExtensionBridge(name);
        var listen = bridge.Listen(_ => throw new Exception("No artwork expected"), token);
        try
        {
            using var pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut, PipeOptions.Asynchronous);
            await pipe.ConnectAsync(2000, token);
            await Send(new { kind = "state", track = new
            {
                title = "Smoke Track", artist = "Smoke Artist", album = "", art = "",
                playing = true, duration = 120, position = 3, volume = 0.5, controls = new[] { "toggle", "invalid" }
            }});
            for (var tries = 0; tries < 40 && bridge.Current is null; tries++) await Task.Delay(25, token);
            if (bridge.Current is not { Title: "Smoke Track", Controls: ["toggle"] }) throw new Exception("Browser metadata bridge");
            var command = bridge.Send("toggle", null, null, token);
            var header = new byte[4];
            await pipe.ReadExactlyAsync(header, token);
            var body = new byte[BinaryPrimitives.ReadInt32LittleEndian(header)];
            await pipe.ReadExactlyAsync(body, token);
            using var message = JsonDocument.Parse(body);
            if (message.RootElement.GetProperty("command").GetString() != "toggle") throw new Exception("Browser command bridge");
            await Send(new { requestId = message.RootElement.GetProperty("requestId").GetString(), ok = true });
            if (!await command) throw new Exception("Browser command acknowledgement");
            await Send(new { kind = "state", track = (object?)null });
            for (var tries = 0; tries < 40 && bridge.Current is not null; tries++) await Task.Delay(25, token);
            if (bridge.Current is not null) throw new Exception("Browser session cleanup");

            async Task Send(object value)
            {
                var data = JsonSerializer.SerializeToUtf8Bytes(value);
                var prefix = new byte[4];
                BinaryPrimitives.WriteInt32LittleEndian(prefix, data.Length);
                await pipe.WriteAsync(prefix, token);
                await pipe.WriteAsync(data, token);
                await pipe.FlushAsync(token);
            }
        }
        finally
        {
            await lifetime.CancelAsync();
            await listen;
        }
    }
}
