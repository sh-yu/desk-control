using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text.Json;
using DeskControl;

internal static class AudioWriteSmoke
{
    public static async Task Run(Identity identity, AudioControl audio, Uri origin, CancellationToken token)
    {
        var initial = audio.Read(false, false) ?? throw new Exception("An active output is required.");
        var trial = initial.Volume >= .02 ? initial.Volume - .02 : initial.Volume + .02;
        var registration = identity.Register("Audio write smoke", Access.Audio);
        using var socket = new ClientWebSocket();
        socket.Options.RemoteCertificateValidationCallback = (_, cert, _, _) => cert?.GetCertHashString(HashAlgorithmName.SHA256)
            .Equals(identity.Pin, StringComparison.OrdinalIgnoreCase) == true;
        socket.Options.SetRequestHeader("Authorization", "Bearer " + registration.Token);
        await socket.ConnectAsync(new UriBuilder(origin) { Scheme = "wss", Path = "/ws/control" }.Uri, token);
        try
        {
            await socket.SendAsync(JsonSerializer.SerializeToUtf8Bytes(new
            {
                protocolVersion = 1, messageType = "audio.volume", sequence = 1, messageId = "volume-test",
                timestamp = 0, payload = new { value = trial }
            }), WebSocketMessageType.Text, true, token);
            var buffer = new byte[16384];
            for (var attempt = 0; attempt < 12; attempt++)
            {
                using var message = new MemoryStream();
                WebSocketReceiveResult frame;
                do
                {
                    frame = await socket.ReceiveAsync(buffer, token);
                    if (frame.MessageType == WebSocketMessageType.Close) throw new Exception("Audio connection closed.");
                    message.Write(buffer, 0, frame.Count);
                } while (!frame.EndOfMessage);
                using var doc = JsonDocument.Parse(message.ToArray());
                if (!doc.RootElement.TryGetProperty("requestId", out var id) || id.GetString() != "volume-test") continue;
                if (doc.RootElement.GetProperty("messageType").GetString() != "connection.result")
                    throw new Exception("The host refused the audio update.");
                if (audio.Read(false, false) is not { } result || result.DeviceId != initial.DeviceId ||
                    Math.Abs(result.Volume - trial) > .005) throw new Exception("The default output did not reflect the command.");
                Console.WriteLine("PASS: authenticated WebSocket command changed the real Windows master volume.");
                return;
            }
            throw new Exception("No response to audio command.");
        }
        finally
        {
            if (audio.Read(false, false) is { } current && current.DeviceId == initial.DeviceId && Math.Abs(current.Volume - trial) < .006)
            {
                audio.Change(null, initial.DeviceId, initial.Volume, null);
                Console.WriteLine("Original Windows volume restored.");
            }
        }
    }
}
