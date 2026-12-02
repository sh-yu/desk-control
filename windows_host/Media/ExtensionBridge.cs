using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.IO.Pipes;
using System.Net;
using System.Text.Json;
using System.Threading.Channels;
using System.Security.Principal;

namespace DeskControl;

internal sealed class ExtensionBridge(string? pipeName = null)
{
    private static readonly string Pipe = "DeskControl.Music." + WindowsIdentity.GetCurrent().User!.Value;
    private static readonly HttpClient ArtworkHttp = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
        { Timeout = TimeSpan.FromSeconds(4) };
    private readonly ConcurrentDictionary<Guid, Browser> browsers = new();
    private Func<byte[], string>? storeArt;
    private Browser? Selected => browsers.Values
        .Where(b => b.Track is not null && Environment.TickCount64 - b.Seen < 6500)
        .OrderByDescending(b => b.Track?.Playing ?? false).ThenByDescending(b => b.Seen).FirstOrDefault();
    public Track? Current => Selected?.Track;

    private sealed class Browser
    {
        public volatile Track? Track;
        public long Seen;
        public volatile Uri[] ArtUrls = [];
        public string? ArtHash;
        public long NextArtAttempt;
        public Channel<object> Outbound { get; } = Channel.CreateBounded<object>(16);
        public ConcurrentDictionary<string, TaskCompletionSource<bool>> Pending { get; } = new();
    }

    public async Task Listen(Func<byte[], string> add, CancellationToken token)
    {
        storeArt = add;
        var handlers = new List<Task>();
        try
        {
            while (!token.IsCancellationRequested)
            {
                handlers.RemoveAll(t => t.IsCompleted);
                if (handlers.Count >= 4) await Task.WhenAny(handlers).WaitAsync(token);
                var pipe = new NamedPipeServerStream(pipeName ?? Pipe, PipeDirection.InOut, 4, PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                try { await pipe.WaitForConnectionAsync(token); }
                catch { pipe.Dispose(); throw; }
                handlers.Add(Handle(pipe, token));
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        finally { await Task.WhenAll(handlers); }
    }

    private async Task Handle(NamedPipeServerStream pipe, CancellationToken shutdown)
    {
        using var transport = pipe;
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(shutdown);
        var token = lifetime.Token;
        var browser = new Browser();
        var id = Guid.NewGuid();
        browsers[id] = browser;
        var writer = Write();
        try
        {
            while (true)
            {
                var raw = await ReadFrame(pipe, token);
                if (raw is null) break;
                using var json = JsonDocument.Parse(raw, new JsonDocumentOptions { MaxDepth = 8 });
                var root = json.RootElement;
                if (root.TryGetProperty("requestId", out var req))
                {
                    if (req.ValueKind == JsonValueKind.String && browser.Pending.TryGetValue(req.GetString()!, out var result))
                        result.TrySetResult(root.TryGetProperty("ok", out var ok) && ok.ValueKind == JsonValueKind.True);
                    continue;
                }
                if (root.GetProperty("kind").GetString() != "state") continue;
                var state = root.GetProperty("track");
                if (state.ValueKind == JsonValueKind.Null)
                {
                    browser.Track = null;
                    continue;
                }
                var artUrls = ArtworkUrls(state);
                if (!artUrls.SequenceEqual(browser.ArtUrls))
                {
                    browser.ArtUrls = artUrls;
                    browser.ArtHash = null;
                    browser.NextArtAttempt = 0;
                }
                if (artUrls.Length > 0 && browser.ArtHash is null && Environment.TickCount64 >= browser.NextArtAttempt)
                {
                    browser.NextArtAttempt = Environment.TickCount64 + 20_000;
                    _ = UpdateArt(browser, browser.ArtUrls, token);
                }
                var allowed = new[] { "toggle", "previous", "next", "seek", "volume", "like", "shuffle", "repeat", "search", "focus" };
                var controls = state.GetProperty("controls").EnumerateArray().Take(20).Select(x => x.GetString())
                    .OfType<string>().Intersect(allowed).ToArray();
                var length = ReadNumber(state, "duration");
                var position = Math.Min(length, ReadNumber(state, "position"));
                browser.Track = new(ReadString(state, "title", 256), ReadString(state, "artist", 256),
                    ReadString(state, "album", 256), "YouTube Music · Browser", id.ToString("N"),
                    state.GetProperty("playing").GetBoolean(), position, length, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                    browser.ArtHash, controls, ReadNumber(state, "volume", 1));
                Interlocked.Exchange(ref browser.Seen, Environment.TickCount64);
            }
        }
        catch (Exception ex) when (ex is IOException or JsonException or InvalidOperationException or
            KeyNotFoundException or ArgumentException or OperationCanceledException) { }
        finally
        {
            browsers.TryRemove(id, out _);
            foreach (var pending in browser.Pending.Values) pending.TrySetResult(false);
            await lifetime.CancelAsync();
            await writer;
        }

        async Task Write()
        {
            try
            {
                await foreach (var item in browser.Outbound.Reader.ReadAllAsync(token))
                    await WriteFrame(pipe, JsonSerializer.SerializeToUtf8Bytes(item), token);
            }
            catch (Exception ex) when (ex is IOException or OperationCanceledException) { await lifetime.CancelAsync(); }
        }
    }

    public async Task<bool> Send(string command, double? value, string? argument, CancellationToken token)
    {
        var browser = Selected;
        if (browser?.Track?.Controls.Contains(command) != true) return false;
        var requestId = Guid.NewGuid().ToString("N");
        var completion = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        browser.Pending[requestId] = completion;
        try
        {
            return browser.Outbound.Writer.TryWrite(new { kind = "command", requestId, command, value, argument }) &&
                await completion.Task.WaitAsync(TimeSpan.FromSeconds(3), token);
        }
        catch (TimeoutException) { return false; }
        finally { browser.Pending.TryRemove(requestId, out _); }
    }

    private static Uri[] ArtworkUrls(JsonElement track)
    {
        var urls = new List<string>();
        if (track.TryGetProperty("artwork", out var candidates) && candidates.ValueKind == JsonValueKind.Array)
            urls.AddRange(candidates.EnumerateArray().Take(5).Where(x => x.ValueKind == JsonValueKind.String)
                .Select(x => x.GetString()!));
        urls.Add(ReadString(track, "art", 2048));
        return urls.Where(x => x.Length <= 2048)
            .Select(x => Uri.TryCreate(x, UriKind.Absolute, out var uri) && AllowedArtwork(uri) ? uri : null)
            .OfType<Uri>().Distinct().ToArray();
    }

    internal static bool AllowedArtwork(Uri uri) => uri.IsAbsoluteUri && uri.Scheme == "https" && uri.IsDefaultPort &&
        uri.UserInfo.Length == 0 && uri.Host is ("lh3.googleusercontent.com" or "lh4.googleusercontent.com"
            or "lh5.googleusercontent.com" or "lh6.googleusercontent.com" or "lh3.google.com" or "i.ytimg.com"
            or "i9.ytimg.com" or "yt3.googleusercontent.com" or "yt3.ggpht.com");

    private async Task UpdateArt(Browser browser, Uri[] urls, CancellationToken token)
    {
        foreach (var uri in urls)
        {
            if (!ReferenceEquals(browser.ArtUrls, urls) || token.IsCancellationRequested) return;
            var bytes = await DownloadArtwork(uri, token);
            if (bytes is null) continue;
            if (ReferenceEquals(browser.ArtUrls, urls)) browser.ArtHash = storeArt?.Invoke(bytes);
            return;
        }
    }

    private static async Task<byte[]?> DownloadArtwork(Uri uri, CancellationToken token)
    {
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(4));
            for (var redirect = 0; redirect <= 2; redirect++)
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, uri);
                request.Headers.Accept.ParseAdd("image/jpeg, image/png, image/webp, image/*;q=0.8");
                using var response = await ArtworkHttp.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
                if ((int)response.StatusCode is >= 300 and < 400 &&
                    response.Headers.Location is { } location)
                {
                    var next = new Uri(uri, location);
                    if (!AllowedArtwork(next)) return null;
                    uri = next;
                    continue;
                }
                if (!response.IsSuccessStatusCode || response.Content.Headers.ContentLength is > 512_000) return null;
                using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
                var bytes = new byte[512_001];
                var count = await stream.ReadAtLeastAsync(bytes, bytes.Length, false, deadline.Token);
                return count <= 512_000 && IsArtwork(bytes.AsSpan(0, count)) ? bytes[..count] : null;
            }
        }
        catch (Exception ex) when (ex is IOException or HttpRequestException or OperationCanceledException or UriFormatException) { }
        return null;
    }

    internal static bool IsArtwork(ReadOnlySpan<byte> bytes) =>
        bytes.StartsWith(new byte[] { 0xff, 0xd8, 0xff }) ||
        bytes.StartsWith(new byte[] { 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a }) ||
        (bytes.Length >= 12 && bytes.StartsWith("RIFF"u8) && bytes[8..12].SequenceEqual("WEBP"u8));

    public static async Task Relay()
    {
        using var pipe = new NamedPipeClientStream(".", Pipe, PipeDirection.InOut, PipeOptions.Asynchronous);
        using var input = Console.OpenStandardInput();
        using var output = Console.OpenStandardOutput();
        using var cancel = new CancellationTokenSource();
        try
        {
            await pipe.ConnectAsync(3000);
            var incoming = Forward(input, pipe, cancel.Token);
            var outgoing = Forward(pipe, output, cancel.Token);
            await Task.WhenAny(incoming, outgoing);
            await cancel.CancelAsync();
            pipe.Dispose();
            await Task.WhenAll(incoming, outgoing).WaitAsync(TimeSpan.FromMilliseconds(700));
        }
        catch (Exception ex) when (ex is IOException or TimeoutException or OperationCanceledException or ObjectDisposedException) { }
    }

    private static async Task Forward(Stream from, Stream to, CancellationToken token)
    {
        while (await ReadFrame(from, token) is { } bytes) await WriteFrame(to, bytes, token);
    }

    private static async Task<byte[]?> ReadFrame(Stream stream, CancellationToken token)
    {
        var header = new byte[4];
        if (await stream.ReadAtLeastAsync(header, 4, false, token) != 4) return null;
        var length = BinaryPrimitives.ReadInt32LittleEndian(header);
        if (length is < 2 or > 32_768) throw new IOException();
        var bytes = new byte[length];
        await stream.ReadExactlyAsync(bytes, token);
        return bytes;
    }

    private static async Task WriteFrame(Stream stream, byte[] bytes, CancellationToken token)
    {
        var header = new byte[4];
        BinaryPrimitives.WriteInt32LittleEndian(header, bytes.Length);
        await stream.WriteAsync(header, token);
        await stream.WriteAsync(bytes, token);
        await stream.FlushAsync(token);
    }

    private static string ReadString(JsonElement element, string key, int length) =>
        element.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String
            ? (value.GetString() ?? "")[..Math.Min(length, value.GetString()!.Length)] : "";
    private static double ReadNumber(JsonElement element, string key, double max = 604800) =>
        element.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.Number &&
            value.TryGetDouble(out var num) && double.IsFinite(num) ? Math.Clamp(num, 0, max) : 0;
}
