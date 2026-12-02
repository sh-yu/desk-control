using System.Net;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using DeskControl;

var directory = Directory.CreateTempSubdirectory("desk-control-smoke-");
try
{
    if (args is ["--emulator-fixture", var pairFile])
    {
        await EmulatorFixture.Run(pairFile, directory.FullName);
        return;
    }
    using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(30));
    var ct = deadline.Token;
    await BridgeSmoke.Run(ct);
    Console.WriteLine("PASS: current-user browser bridge metadata, control acknowledgement and session removal.");
    var identity = new Identity(directory.FullName);
    using var certificate = identity.Certificate;
    var answers = 0;
    var bridge = new ExtensionBridge();
    var audio = new AudioControl();
    var music = new Music(bridge);
    var server = new ControlServer(identity, music, audio, new ActionCatalog(directory.FullName), 0,
        (name, _) =>
        {
            answers++;
            return Task.FromResult<Access?>(name == "declined" ? null : Access.System);
        });
    await using var app = await server.Start(ct);
    try
    {
        var port = new Uri(app.Urls.Single()).Port;
        var origin = new Uri($"https://127.0.0.1:{port}/");
        using var trusted = Client(identity.Pin);
        using var untrusted = Client(new string('0', 64));
        await Throws<HttpRequestException>(() => untrusted.GetAsync(new Uri(origin, "/ws/control"), ct));
        using var noAuth = await trusted.GetAsync(new Uri(origin, "/ws/control"), ct);
        Check(noAuth.StatusCode == HttpStatusCode.Unauthorized, "Unauthenticated control");
        using var web = new HttpRequestMessage(HttpMethod.Get, new Uri(origin, "/ws/control"));
        web.Headers.TryAddWithoutValidation("Origin", "https://example.test");
        using var reject = await trusted.SendAsync(web, ct);
        Check(reject.StatusCode == HttpStatusCode.Forbidden, "Cross-origin request");
        using var invalid = await Pair("smoke", new string('0', 48));
        Check(invalid.StatusCode == HttpStatusCode.Unauthorized && answers == 0, "Invalid pairing seed");
        using var declined = await Pair("declined", identity.OpenPairing());
        Check(declined.StatusCode == HttpStatusCode.Forbidden && answers == 1, "PC approval required");
        var oneTime = identity.OpenPairing();
        using var paired = await Pair("smoke", oneTime);
        paired.EnsureSuccessStatusCode();
        using var response = await paired.Content.ReadFromJsonAsync<JsonDocument>(cancellationToken: ct)
            ?? throw new Exception("Missing pair response.");
        var deviceId = response.RootElement.GetProperty("id").GetString()!;
        var token = response.RootElement.GetProperty("token").GetString()!;
        Check(!File.ReadAllText(Path.Combine(directory.FullName, "devices.json")).Contains(token, StringComparison.Ordinal), "Token at rest");
        using var replay = await Pair("smoke", oneTime);
        Check(replay.StatusCode == HttpStatusCode.Unauthorized && answers == 2, "One-time pairing");
        var png = Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a1u8AAAAASUVORK5CYII=");
        var hash = music.AddArt(png);
        Check(hash == music.AddArt(png) && hash == Convert.ToHexStringLower(SHA256.HashData(png)), "Artwork hashing");
        using var noMedia = new HttpRequestMessage(HttpMethod.Get, new Uri(origin, "/art/" + hash));
        noMedia.Headers.Authorization = new("Bearer", token);
        using var noMediaReply = await trusted.SendAsync(noMedia, ct);
        Check(noMediaReply.StatusCode == HttpStatusCode.Forbidden, "Artwork permission");
        var mediaToken = identity.Register("Music smoke", Access.Media).Token;
        using var mediaGet = new HttpRequestMessage(HttpMethod.Get, new Uri(origin, "/art/" + hash));
        mediaGet.Headers.Authorization = new("Bearer", mediaToken);
        using var mediaReply = await trusted.SendAsync(mediaGet, ct);
        mediaReply.EnsureSuccessStatusCode();
        var downloaded = await mediaReply.Content.ReadAsByteArrayAsync(ct);
        Check(png.AsSpan().SequenceEqual(downloaded), "Artwork binary round trip");
        using var ws = new ClientWebSocket();
        ws.Options.RemoteCertificateValidationCallback = (_, cert, _, _) => cert?.GetCertHashString(HashAlgorithmName.SHA256)
            .Equals(identity.Pin, StringComparison.OrdinalIgnoreCase) == true;
        ws.Options.SetRequestHeader("Authorization", "Bearer " + token);
        await ws.ConnectAsync(new UriBuilder(origin) { Scheme = "wss", Path = "/ws/control" }.Uri, ct);
        await Expect("connection.hello");
        using (var caps = await Expect("connection.capabilities"))
            Check(caps.RootElement.GetProperty("payload").GetProperty("access").GetInt32() == (int)Access.System, "Capability enforcement");
        await Send("connection.subscribe", 1, new { view = "system" });
        using (var snapshot = await Expect("system.metrics"))
            Check(snapshot.RootElement.GetProperty("payload").TryGetProperty("uptime", out _), "System snapshot");
        await Send("audio.volume", 2, new { value = 0.5 });
        using (var forbidden = await Expect("connection.error"))
            Check(forbidden.RootElement.GetProperty("payload").GetProperty("code").GetString() == "forbidden", "Permission enforcement");
        await Send("connection.heartbeat", 3, new { });
        using (await Expect("connection.heartbeat")) { }
        await Send("connection.heartbeat", 3, new { });
        await WaitClosed(ws);
        using var large = new ClientWebSocket();
        large.Options.RemoteCertificateValidationCallback = (_, cert, _, _) => cert?.GetCertHashString(HashAlgorithmName.SHA256)
            .Equals(identity.Pin, StringComparison.OrdinalIgnoreCase) == true;
        large.Options.SetRequestHeader("Authorization", "Bearer " + token);
        await large.ConnectAsync(new UriBuilder(origin) { Scheme = "wss", Path = "/ws/control" }.Uri, ct);
        await large.SendAsync(Encoding.UTF8.GetBytes(new string('a', 16_385)), WebSocketMessageType.Text, true, ct);
        await WaitClosed(large);
        identity.Update(deviceId, null);
        server.Disconnect(deviceId);
        using var revoked = new HttpRequestMessage(HttpMethod.Get, new Uri(origin, "/ws/control"));
        revoked.Headers.Authorization = new("Bearer", token);
        using var denied = await trusted.SendAsync(revoked, ct);
        Check(denied.StatusCode == HttpStatusCode.Unauthorized, "Token revocation");
        Check(!Music.IsNamedMusicClient("Chrome") && !Music.IsNamedMusicClient("Microsoft.MicrosoftEdge"), "Ambiguous media source");
        var current = audio.Read(true, true);
        Console.WriteLine(current is null ? "Core Audio read: no active endpoint" : $"Core Audio read: {current.Outputs.Length} outputs, {current.Apps.Length} sessions");
        if (args.Contains("--audio-write-smoke", StringComparer.Ordinal)) await AudioWriteSmoke.Run(identity, audio, origin, ct);
        Console.WriteLine("PASS: certificate pin, origin, authentication, approval, one-time seed, token storage, artwork access, capabilities, heartbeat, sequence, size and revocation.");

        Task<HttpResponseMessage> Pair(string phone, string code) =>
            trusted.PostAsJsonAsync(new Uri(origin, "/pair"), new { name = phone, code }, ct);

        Task Send(string type, long sequence, object payload) => ws.SendAsync(
            JsonSerializer.SerializeToUtf8Bytes(new { protocolVersion = 1, messageType = type,
                sequence, messageId = sequence.ToString(), timestamp = 0, payload }),
            WebSocketMessageType.Text, true, ct);

        async Task<JsonDocument> Expect(string kind)
        {
            for (var i = 0; i < 24; i++)
            {
                var bytes = new byte[65536];
                using var message = new MemoryStream();
                WebSocketReceiveResult frame;
                do
                {
                    frame = await ws.ReceiveAsync(bytes, ct);
                    Check(frame.MessageType == WebSocketMessageType.Text, $"Expected {kind}, connection closed");
                    message.Write(bytes, 0, frame.Count);
                } while (!frame.EndOfMessage);
                var doc = JsonDocument.Parse(message.ToArray());
                if (doc.RootElement.GetProperty("messageType").GetString() == kind) return doc;
                doc.Dispose();
            }
            throw new Exception($"Missing event {kind}.");
        }

        async Task WaitClosed(ClientWebSocket client)
        {
            using var shortDeadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
            shortDeadline.CancelAfter(TimeSpan.FromSeconds(4));
            try
            {
                while ((await client.ReceiveAsync(new byte[65536], shortDeadline.Token)).MessageType != WebSocketMessageType.Close) { }
            }
            catch (WebSocketException) { }
        }
    }
    finally { await app.StopAsync(CancellationToken.None); }
}
finally { directory.Delete(true); }

static HttpClient Client(string pin) => new(new HttpClientHandler
{
    UseProxy = false,
    AllowAutoRedirect = false,
    ServerCertificateCustomValidationCallback = (_, cert, _, _) =>
        cert?.GetCertHashString(HashAlgorithmName.SHA256).Equals(pin, StringComparison.OrdinalIgnoreCase) == true
});

static void Check(bool ok, string description)
{
    if (!ok) throw new Exception(description);
}

static async Task Throws<T>(Func<Task> body) where T : Exception
{
    try { await body(); }
    catch (T) { return; }
    throw new Exception($"Expected {typeof(T).Name}");
}
