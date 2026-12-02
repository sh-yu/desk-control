using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Security.Cryptography;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace DeskControl;

internal sealed record Track(string Title, string Artist, string Album, string Source, string Session,
    bool Playing, double Position, double Duration, long ObservedAt, string? Art, string[] Controls,
    double? Volume = null, bool? Liked = null, bool? Shuffle = null, string? Repeat = null);

internal sealed class Music(ExtensionBridge extension)
{
    private GlobalSystemMediaTransportControlsSessionManager? manager;
    private readonly SemaphoreSlim gate = new(1, 1);
    private string? artKey;
    private string? artHash;
    private byte[]? artwork;
    private readonly object artGate = new();
    private readonly Dictionary<string, byte[]> images = [];

    public async Task<Track?> Read(CancellationToken token)
    {
        if (extension.Current is { } browser) return browser;
        await gate.WaitAsync(token);
        try
        {
            var session = await Find();
            if (session is null) return null;
            var media = await session.TryGetMediaPropertiesAsync();
            if (string.IsNullOrWhiteSpace(media.Title)) return null;
            var info = session.GetPlaybackInfo();
            var timeline = session.GetTimelineProperties();
            var c = info.Controls;
            List<string> commands = [];
            if (c.IsPlayPauseToggleEnabled || c.IsPlayEnabled || c.IsPauseEnabled) commands.Add("toggle");
            if (c.IsPreviousEnabled) commands.Add("previous");
            if (c.IsNextEnabled) commands.Add("next");
            if (c.IsPlaybackPositionEnabled) commands.Add("seek");
            var key = string.Join('\0', session.SourceAppUserModelId, media.Title, media.Artist, media.AlbumTitle, media.TrackNumber);
            if (key != artKey)
            {
                artKey = key;
                artwork = await Thumbnail(media.Thumbnail);
                artHash = artwork is null ? null : AddArt(artwork);
            }
            var playing = info.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            var now = DateTimeOffset.UtcNow;
            var duration = Math.Max(0, (timeline.EndTime - timeline.StartTime).TotalSeconds);
            var position = (timeline.Position - timeline.StartTime).TotalSeconds;
            if (playing && timeline.LastUpdatedTime != default)
                position += Math.Max(0, (now - timeline.LastUpdatedTime).TotalSeconds) * (info.PlaybackRate ?? 1);
            return new(media.Title, media.Artist, media.AlbumTitle, "GSMTC", session.SourceAppUserModelId, playing,
                Math.Clamp(position, 0, duration), duration, now.ToUnixTimeMilliseconds(), artHash, [.. commands]);
        }
        finally { gate.Release(); }
    }

    public async Task<bool> Command(string command, double? value, string? argument, CancellationToken token)
    {
        if (extension.Current is not null) return await extension.Send(command, value, argument, token);
        await gate.WaitAsync(token);
        try
        {
            var session = await Find();
            if (session is null) return false;
            var info = session.GetPlaybackInfo();
            var timeline = session.GetTimelineProperties();
            var c = info.Controls;
            return command switch
            {
                "toggle" when c.IsPlayPauseToggleEnabled => await session.TryTogglePlayPauseAsync(),
                "toggle" when info.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing && c.IsPauseEnabled => await session.TryPauseAsync(),
                "toggle" when c.IsPlayEnabled => await session.TryPlayAsync(),
                "previous" when c.IsPreviousEnabled => await session.TrySkipPreviousAsync(),
                "next" when c.IsNextEnabled => await session.TrySkipNextAsync(),
                "seek" when c.IsPlaybackPositionEnabled && value is >= 0 &&
                    value <= (timeline.EndTime - timeline.StartTime).TotalSeconds =>
                    await session.TryChangePlaybackPositionAsync((timeline.StartTime + TimeSpan.FromSeconds(value.Value)).Ticks),
                _ => false
            };
        }
        finally { gate.Release(); }
    }

    public string AddArt(byte[] bytes)
    {
        var hash = Convert.ToHexStringLower(SHA256.HashData(bytes));
        lock (artGate)
        {
            if (images.ContainsKey(hash)) return hash;
            if (images.Count >= 12) images.Remove(images.Keys.First());
            images[hash] = bytes;
        }
        return hash;
    }

    public byte[]? GetArt(string hash)
    {
        lock (artGate) return images.GetValueOrDefault(hash);
    }

    private async Task<GlobalSystemMediaTransportControlsSession?> Find()
    {
        manager ??= await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
        return manager.GetSessions().Where(s => IsNamedMusicClient(s.SourceAppUserModelId))
            .OrderByDescending(s => s.GetPlaybackInfo().PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)
            .FirstOrDefault();
    }

    internal static bool IsNamedMusicClient(string source) => source.Contains("YouTubeMusic", StringComparison.OrdinalIgnoreCase)
        || source.Contains("YouTube Music", StringComparison.OrdinalIgnoreCase)
        || source.Contains("youtube-music", StringComparison.OrdinalIgnoreCase);

    private static async Task<byte[]?> Thumbnail(IRandomAccessStreamReference? reference)
    {
        if (reference is null) return null;
        try
        {
            using var stream = await reference.OpenReadAsync();
            if (stream.Size is 0 or > 4_000_000) return null;
            using var input = stream.AsStreamForRead();
            using var image = Image.FromStream(input);
            if (image.Width > 8192 || image.Height > 8192) return null;
            var scale = Math.Min(1d, 400d / Math.Max(image.Width, image.Height));
            using var resized = new Bitmap(Math.Max(1, (int)(image.Width * scale)), Math.Max(1, (int)(image.Height * scale)));
            using (var graphics = Graphics.FromImage(resized))
            {
                graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                graphics.DrawImage(image, 0, 0, resized.Width, resized.Height);
            }
            using var result = new MemoryStream();
            resized.Save(result, ImageFormat.Jpeg);
            return result.Length <= 512_000 ? result.ToArray() : null;
        }
        catch (ArgumentException) { return null; }
        catch (System.Runtime.InteropServices.COMException) { return null; }
    }
}
