using System.Collections.Concurrent;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;

namespace DeskControl;

internal sealed class ControlServer(Identity identity, Music music, AudioControl audio, ActionCatalog actions, int port,
    Func<string, CancellationToken, Task<Access?>> approve, IPAddress? bindAddress = null)
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly ConcurrentDictionary<Guid, (string Id, CancellationTokenSource Source)> live = new();
    private readonly SemaphoreSlim inputSeat = new(1, 1);
    private readonly SemaphoreSlim pairingSeat = new(1, 1);
    private readonly SemaphoreSlim socketSeats = new(24, 24);
    private readonly SystemMetrics metrics = new();
    private volatile bool inputEnabled = true;
    private volatile bool actionsEnabled = true;
    public bool InputEnabled { get => inputEnabled; set => inputEnabled = value; }
    public bool ActionsEnabled { get => actionsEnabled; set => actionsEnabled = value; }

    public void Disconnect(string id)
    {
        foreach (var entry in live.Values.Where(x => x.Id == id))
            try { entry.Source.Cancel(); } catch (ObjectDisposedException) { }
    }

    public async Task<WebApplication> Start(CancellationToken token)
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(o =>
        {
            o.AddServerHeader = false;
            o.Limits.MaxConcurrentConnections = 64;
            o.Limits.MaxConcurrentUpgradedConnections = 24;
            o.Limits.MaxRequestBodySize = 4096;
            o.Limits.RequestHeadersTimeout = TimeSpan.FromSeconds(5);
            o.Listen(bindAddress ?? IPAddress.Any, port, endpoint =>
            {
                endpoint.Protocols = Microsoft.AspNetCore.Server.Kestrel.Core.HttpProtocols.Http1;
                endpoint.UseHttps(identity.Certificate);
            });
        });
        var app = builder.Build();
        app.Use(async (context, next) =>
        {
            if (context.Request.Headers.ContainsKey("Origin") || !OnLan(context.Connection.RemoteIpAddress))
            {
                context.Response.StatusCode = 403;
                return;
            }
            context.Response.Headers.CacheControl = "no-store";
            await next(context);
        });
        app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = TimeSpan.FromSeconds(8) });
        app.MapPost("/pair", (Delegate)Pair);
        app.MapGet("/ws/control", c => Socket(c, false));
        app.MapGet("/ws/input", c => Socket(c, true));
        app.MapGet("/art/{hash}", (HttpContext c, string hash) =>
        {
            var device = Authenticate(c);
            if (device is null) return Results.Unauthorized();
            if (!device.Access.HasFlag(Access.Media)) return Results.StatusCode(403);
            return hash.Length == 64 && music.GetArt(hash) is { } bytes
                ? Results.Bytes(bytes, "application/octet-stream") : Results.NotFound();
        });
        await app.StartAsync(token);
        return app;
    }

    private async Task<IResult> Pair(HttpContext context)
    {
        if (!await pairingSeat.WaitAsync(0, context.RequestAborted)) return Results.StatusCode(429);
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(context.RequestAborted);
            deadline.CancelAfter(TimeSpan.FromSeconds(65));
            using var bodyDeadline = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token);
            bodyDeadline.CancelAfter(TimeSpan.FromSeconds(4));
            using var json = await JsonDocument.ParseAsync(context.Request.Body, new JsonDocumentOptions { MaxDepth = 4 }, bodyDeadline.Token);
            var root = json.RootElement;
            var name = Value(root, "name", 64).Trim();
            if (name.Length == 0 || name.Any(char.IsControl)) return Results.BadRequest();
            if (!identity.ConsumePairing(Value(root, "code", 48))) return Results.Unauthorized();
            var access = await approve(name, deadline.Token);
            if (access is null) return Results.StatusCode(403);
            deadline.Token.ThrowIfCancellationRequested();
            var device = identity.Register(name, access.Value);
            return Results.Json(new { device.Token, device.Device.Id, device.Device.Expires, pc = Environment.MachineName });
        }
        catch (OperationCanceledException) { return Results.StatusCode(408); }
        catch (Exception ex) when (ex is JsonException or ArgumentException or InvalidOperationException or KeyNotFoundException or IOException)
        { return Results.BadRequest(); }
        finally { pairingSeat.Release(); }
    }

    private async Task Socket(HttpContext context, bool input)
    {
        var device = Authenticate(context);
        if (device is null) { context.Response.StatusCode = 401; return; }
        if (!context.WebSockets.IsWebSocketRequest) { context.Response.StatusCode = 400; return; }
        if (!await socketSeats.WaitAsync(0, context.RequestAborted)) { context.Response.StatusCode = 429; return; }
        var ownsInput = false;
        try
        {
            if (input)
            {
                ownsInput = await inputSeat.WaitAsync(0, context.RequestAborted);
                if (!ownsInput) { context.Response.StatusCode = 409; return; }
            }
            if (input && (!inputEnabled || (device.Access & (Access.Keyboard | Access.Mouse)) == 0))
            {
                context.Response.StatusCode = 403;
                return;
            }
            await RunSocket(context, input, device);
        }
        finally
        {
            if (ownsInput) inputSeat.Release();
            socketSeats.Release();
        }
    }

    private async Task RunSocket(HttpContext context, bool input, Device device)
    {
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(context.RequestAborted);
        var token = lifetime.Token;
        var id = Guid.NewGuid();
        using var socket = await context.WebSockets.AcceptWebSocketAsync();
        live[id] = (device.Id, lifetime);
        using var remote = input ? new RemoteInput() : null;
        using var rate = new TokenBucketRateLimiter(new TokenBucketRateLimiterOptions
        {
            AutoReplenishment = true, QueueLimit = 0, TokenLimit = input ? 180 : 32,
            TokensPerPeriod = input ? 35 : 6, ReplenishmentPeriod = TimeSpan.FromMilliseconds(200)
        });
        var state = new Subscription();
        var sendGate = new SemaphoreSlim(1, 1);
        var last = Environment.TickCount64;
        long outgoing = 0;
        long incoming = 0;
        var watchdog = Watchdog();
        Task events = Task.CompletedTask;
        try
        {
            await Send("connection.hello", new { pc = Environment.MachineName, channel = input ? "input" : "control" });
            if (!input) events = Task.Run(Publish, token);
            while (!token.IsCancellationRequested)
            {
                using var frame = await Receive(socket, token);
                if (frame is null) break;
                using var permit = rate.AttemptAcquire();
                if (!permit.IsAcquired) break;
                var root = frame.RootElement;
                var kind = Value(root, "messageType", 64);
                var message = Value(root, "messageId", 64);
                if (root.GetProperty("protocolVersion").GetInt32() != 1 ||
                    !root.GetProperty("sequence").TryGetInt64(out var seq) || seq <= incoming || message.Length == 0) break;
                incoming = seq;
                Interlocked.Exchange(ref last, Environment.TickCount64);
                var p = root.GetProperty("payload");
                if (p.ValueKind != JsonValueKind.Object) break;
                try
                {
                    if (kind == "connection.heartbeat") { if (!input) await Send("connection.heartbeat", new { }); continue; }
                    if (kind == "connection.subscribe" && !input)
                    {
                        var view = Value(p, "view", 16);
                        if (view is not ("home" or "remote" or "audio" or "actions" or "system")) throw new ArgumentException();
                        state.View = view;
                        Interlocked.Increment(ref state.Revision);
                        continue;
                    }
                    if (kind == "input.release_all" && input)
                    {
                        remote!.ReleaseMouse();
                        remote.ReleaseKeyboard();
                        continue;
                    }
                    if (!identity.IsCurrent(device)) break;
                    var requirement = Required(kind, input);
                    if (requirement == 0 || !device.Access.HasFlag(requirement)) throw new UnauthorizedAccessException();
                    await Dispatch(kind, p, remote, device.Access, token);
                    if (!kind.StartsWith("input.", StringComparison.Ordinal)) await Send("connection.result", new { ok = true }, message);
                }
                catch (Exception ex) when (ex is ArgumentException or InvalidOperationException or KeyNotFoundException or
                    UnauthorizedAccessException or COMException or System.ComponentModel.Win32Exception or IOException or InvalidCastException)
                {
                    await Send("connection.error", new { code = ex is UnauthorizedAccessException ? "forbidden" : "unavailable" }, message);
                }
            }
        }
        catch (Exception ex) when (ex is JsonException or WebSocketException or OperationCanceledException or
            InvalidOperationException or ArgumentException or KeyNotFoundException or IOException) { }
        finally
        {
            remote?.Dispose();
            await lifetime.CancelAsync();
            try { await Task.WhenAll(watchdog, events); }
            catch (Exception ex) when (ex is OperationCanceledException or WebSocketException or ObjectDisposedException or IOException) { }
            live.TryRemove(id, out _);
            sendGate.Dispose();
        }

        async Task Watchdog()
        {
            using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(250));
            while (await timer.WaitForNextTickAsync(token))
            {
                if (Environment.TickCount64 - Interlocked.Read(ref last) < 10_000 &&
                    identity.IsCurrent(device) && (!input || inputEnabled)) continue;
                await lifetime.CancelAsync();
                socket.Abort();
                return;
            }
        }

        async Task Send(string kind, object payload, string? requestId = null)
        {
            await sendGate.WaitAsync(token);
            try
            {
                var number = ++outgoing;
                var bytes = JsonSerializer.SerializeToUtf8Bytes(new
                {
                    protocolVersion = 1, messageType = kind, messageId = number.ToString(), sequence = number,
                    timestamp = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), payload, requestId
                }, Json);
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                deadline.CancelAfter(TimeSpan.FromSeconds(3));
                await socket.SendAsync(bytes, WebSocketMessageType.Text, true, deadline.Token);
            }
            finally { sendGate.Release(); }
        }

        async Task Publish()
        {
            try
            {
                string? lastAudio = null;
                long nextMusic = 0, nextSystem = 0;
                var viewRevision = -1;
                bool? lastActionsEnabled = null;
                do
                {
                    var now = Environment.TickCount64;
                    var view = state.View;
                    var rev = Volatile.Read(ref state.Revision);
                    var canExecute = actionsEnabled && device.Access.HasFlag(Access.Actions);
                    if (rev != viewRevision || lastActionsEnabled != canExecute)
                    {
                        viewRevision = rev;
                        lastActionsEnabled = canExecute;
                        lastAudio = null;
                        nextMusic = nextSystem = 0;
                        await Send("connection.capabilities", new
                        {
                            access = (int)device.Access,
                            actions = canExecute ? actions.List()
                                .Where(x => !actions.RequiresKeyboard(x) || device.Access.HasFlag(Access.Keyboard)).Select(x => new { x.Id, x.Name, keyboard = actions.RequiresKeyboard(x) }) : null
                        });
                    }
                    if (device.Access.HasFlag(Access.Audio) && view is "home" or "audio" or "remote")
                    {
                        AudioState? change;
                        try { change = audio.Read(view is "home" or "audio", view == "audio"); }
                        catch (COMException) { change = null; }
                        var serial = JsonSerializer.Serialize(change, Json);
                        if (serial != lastAudio)
                        {
                            lastAudio = serial;
                            await Send("audio.state", new { audio = change });
                        }
                    }
                    if (device.Access.HasFlag(Access.Media) && view is "home" or "remote" && now >= nextMusic)
                    {
                        nextMusic = now + 1200;
                        Track? track;
                        try { track = await music.Read(token); }
                        catch (Exception ex) when (ex is COMException or IOException or InvalidOperationException) { track = null; }
                        await Send("media.state", new { track });
                    }
                    if (device.Access.HasFlag(Access.System) && view is "home" or "system" && now >= nextSystem)
                    {
                        nextSystem = now + (view == "system" ? 1000 : 2500);
                        await Send("system.metrics", metrics.Read());
                    }
                    await Task.Delay(150, token);
                } while (!token.IsCancellationRequested);
            }
            catch (Exception ex) when (ex is OperationCanceledException or WebSocketException or IOException or
                ObjectDisposedException or InvalidOperationException or COMException or NetworkInformationException)
            {
                await lifetime.CancelAsync();
                socket.Abort();
            }
        }
    }

    private async Task Dispatch(string kind, JsonElement p, RemoteInput? input, Access access, CancellationToken token)
    {
        switch (kind)
        {
            case "media.control":
                var command = Value(p, "command", 24);
                var argument = Optional(p, "argument", 160);
                if (!await music.Command(command, Number(p, "value"), argument, token)) throw new InvalidOperationException();
                break;
            case "audio.volume": audio.Change(SessionIds(p), Optional(p, "output", 1024), Number(p, "value") ?? throw new ArgumentException(), null); break;
            case "audio.mute": audio.Change(SessionIds(p), null, null, p.GetProperty("muted").GetBoolean()); break;
            case "audio.device.select": audio.Select(Value(p, "id", 1024)); break;
            case "system.power":
                var action = Value(p, "action", 20);
                if (action is "sleep" or "shutdown" or "restart" &&
                    !(p.TryGetProperty("confirmed", out var confirm) && confirm.ValueKind == JsonValueKind.True))
                    throw new ArgumentException();
                PowerControl.Execute(action);
                break;
            case "action.execute":
                if (!actionsEnabled) throw new UnauthorizedAccessException();
                if (input is not null && (!inputEnabled || !access.HasFlag(Access.Keyboard))) throw new UnauthorizedAccessException();
                await actions.Execute(Value(p, "id", 64), input, () => actionsEnabled && (input is null || inputEnabled), token);
                break;
            default:
                if (input is null || !inputEnabled) throw new UnauthorizedAccessException();
                switch (kind)
                {
                    case "input.mouse.move": input.Move(Int(p, "x", 500), Int(p, "y", 500)); break;
                    case "input.mouse.scroll": input.Scroll(Int(p, "x", 1200), Int(p, "y", 1200)); break;
                    case "input.gesture.zoom": input.Zoom(Int(p, "step", 120)); break;
                    case "input.mouse.click": input.Click(Int(p, "button", 2)); break;
                    case "input.mouse.button": input.Button(Int(p, "button", 2), p.GetProperty("down").GetBoolean()); break;
                    case "input.keyboard.down": input.Key(Int(p, "key", 255), true); break;
                    case "input.keyboard.up": input.Key(Int(p, "key", 255), false); break;
                    case "input.keyboard.shortcut":
                        input.Shortcut(p.GetProperty("keys").EnumerateArray().Take(5).Select(x => x.GetInt32()).ToArray()); break;
                    case "input.keyboard.text": input.Text(Value(p, "text", 1024), Int(p, "erase", 128)); break;
                    default: throw new ArgumentException();
                }
                break;
        }
    }

    private Device? Authenticate(HttpContext c)
    {
        var header = c.Request.Headers.Authorization.ToString();
        return header.StartsWith("Bearer ", StringComparison.Ordinal) ? identity.Authenticate(header[7..]) : null;
    }

    internal static bool OnLan(IPAddress? remote)
    {
        if (remote is null) return false;
        if (IPAddress.IsLoopback(remote)) return true;
        if (remote.IsIPv4MappedToIPv6) remote = remote.MapToIPv4();
        if (remote.AddressFamily != AddressFamily.InterNetwork) return false;
        var bytes = remote.GetAddressBytes();
        if (!(bytes[0] == 10 || bytes[0] == 172 && bytes[1] is >= 16 and <= 31 || bytes[0] == 192 && bytes[1] == 168 ||
            bytes[0] == 169 && bytes[1] == 254 || bytes[0] == 100 && bytes[1] is >= 64 and <= 127)) return false;
        var address = BitConverter.ToUInt32(bytes);
        return Interfaces().Any(i => i.IPv4Mask is { } mask &&
            (address & BitConverter.ToUInt32(mask.GetAddressBytes())) ==
            (BitConverter.ToUInt32(i.Address.GetAddressBytes()) & BitConverter.ToUInt32(mask.GetAddressBytes())));
    }

    internal static IEnumerable<UnicastIPAddressInformation> Interfaces() => NetworkInterface.GetAllNetworkInterfaces()
        .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
        .SelectMany(n => n.GetIPProperties().UnicastAddresses).Where(i => i.Address.AddressFamily == AddressFamily.InterNetwork);

    private static Access Required(string kind, bool input) => (kind, input) switch
    {
        ("media.control", false) => Access.Media,
        ("audio.volume" or "audio.mute" or "audio.device.select", false) => Access.Audio,
        ("system.power", false) => Access.Power,
        ("action.execute", _) => Access.Actions,
        ("input.mouse.move" or "input.mouse.scroll" or "input.mouse.click" or "input.mouse.button", true) => Access.Mouse,
        ("input.gesture.zoom", true) => Access.Mouse | Access.Keyboard,
        ("input.keyboard.down" or "input.keyboard.up" or "input.keyboard.shortcut" or "input.keyboard.text", true) => Access.Keyboard,
        _ => 0
    };

    internal static string Value(JsonElement p, string key, int size)
    {
        var value = p.GetProperty(key).GetString() ?? throw new ArgumentException();
        return value.Length <= size ? value : throw new ArgumentException();
    }

    private static string? Optional(JsonElement p, string key, int length) =>
        p.TryGetProperty(key, out var v) && v.ValueKind != JsonValueKind.Null ? Value(p, key, length) : null;
    private static string[]? SessionIds(JsonElement p)
    {
        var single = Optional(p, "id", 1024);
        if (!p.TryGetProperty("ids", out var ids)) return single is null ? null : [single];
        if (single is not null || ids.GetArrayLength() is < 1 or > 120) throw new ArgumentException();
        return ids.EnumerateArray().Select(x => x.GetString() is { Length: > 0 and <= 1024 } id ? id : throw new ArgumentException()).Distinct().ToArray();
    }

    private static int Int(JsonElement p, string key, int max) =>
        p.GetProperty(key).TryGetInt32(out var v) && v >= -max && v <= max ? v : throw new ArgumentException();
    private static double? Number(JsonElement p, string key) =>
        !p.TryGetProperty(key, out var v) || v.ValueKind == JsonValueKind.Null ? null :
        v.TryGetDouble(out var number) && double.IsFinite(number) ? number : throw new ArgumentException();

    private static async Task<JsonDocument?> Receive(WebSocket socket, CancellationToken token)
    {
        var data = new byte[16_385];
        var length = 0;
        while (length < data.Length)
        {
            var result = await socket.ReceiveAsync(data.AsMemory(length), token);
            if (result.MessageType == WebSocketMessageType.Close) return null;
            if (result.MessageType != WebSocketMessageType.Text) throw new JsonException();
            length += result.Count;
            if (length > 16_384) throw new JsonException();
            if (result.EndOfMessage) return JsonDocument.Parse(data.AsMemory(0, length), new JsonDocumentOptions { MaxDepth = 10 });
        }
        throw new JsonException();
    }

    private sealed class Subscription { public volatile string View = "home"; public int Revision; }
}
