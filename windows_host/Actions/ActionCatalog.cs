using System.Diagnostics;
using System.Text.Json;

namespace DeskControl;

internal sealed record MacroStep(string Id, int DelayMs);
internal sealed record LaunchAction(string Id, string Name, string? Executable, int[]? Keys, MacroStep[]? Steps = null);

internal sealed class ActionCatalog
{
    private readonly object gate = new();
    private readonly string file;
    private readonly LaunchAction[] builtIn =
    [
        new("switch", "Alt + Tab", null, [18, 9]), new("taskview", "Win + Tab", null, [91, 9]),
        new("desktop", "Win + D", null, [91, 68]), new("files", "Win + E", null, [91, 69]),
        new("close-tab", "Ctrl + W", null, [17, 87]), new("new-tab", "Ctrl + T", null, [17, 84]),
        new("restore-tab", "Ctrl + Shift + T", null, [17, 16, 84]), new("address", "Ctrl + L", null, [17, 76]),
        new("fullscreen", "F11", null, [122]), new("close", "Alt + F4", null, [18, 115]),
        new("back", "Browser back", null, [166]), new("forward", "Browser forward", null, [167]),
        new("reload", "F5", null, [116]), new("screenshot", "Print Screen", null, [44]),
        new("taskmgr", "Task Manager", null, [17, 16, 27]),
        new("notepad", "Notepad", Path.Combine(Environment.SystemDirectory, "notepad.exe"), null),
    ];
    private List<LaunchAction> custom;

    public ActionCatalog(string? directory = null)
    {
        file = Path.Combine(directory ?? Identity.DirectoryPath, "actions.json");
        custom = File.Exists(file) ? JsonSerializer.Deserialize<List<LaunchAction>>(File.ReadAllBytes(file)) ?? [] : [];
    }

    public LaunchAction[] List()
    {
        lock (gate) return [.. builtIn, .. custom];
    }

    public void Register(string path)
    {
        if (!Path.IsPathFullyQualified(path) || Path.GetExtension(path) is not { } ext ||
            !ext.Equals(".exe", StringComparison.OrdinalIgnoreCase) || !File.Exists(path)) throw new ArgumentException();
        Save(new(Guid.NewGuid().ToString("N"), Path.GetFileNameWithoutExtension(path), path, null));
    }

    public bool RequiresKeyboard(LaunchAction action) => action.Keys is not null ||
        action.Steps?.Any(step => List().Any(x => x.Id == step.Id && x.Keys is not null)) == true;

    public void RegisterMacro(string name, MacroStep[] steps)
    {
        if (name.Trim().Length is < 1 or > 64 || name.Any(char.IsControl) ||
            steps.Length is < 2 or > 6 || steps.Any(s => s.DelayMs is < 0 or > 1500) ||
            steps.Sum(s => s.DelayMs) > 3000) throw new ArgumentException();
        var allowed = List().Where(x => x.Steps is null).Select(x => x.Id).ToHashSet();
        if (!steps.All(s => allowed.Contains(s.Id))) throw new ArgumentException();
        Save(new(Guid.NewGuid().ToString("N"), name.Trim(), null, null, steps));
    }

    private void Save(LaunchAction action)
    {
        lock (gate)
        {
            var next = new List<LaunchAction>(custom) { action };
            File.WriteAllBytes(file + ".new", JsonSerializer.SerializeToUtf8Bytes(next));
            File.Move(file + ".new", file, true);
            custom = next;
        }
    }

    public async Task Execute(string id, RemoteInput? input, Func<bool> enabled, CancellationToken token)
    {
        var catalog = List();
        var action = catalog.FirstOrDefault(x => x.Id == id) ?? throw new ArgumentException();
        if (action.Steps is not { } steps)
        {
            Run(action, input);
            return;
        }
        if (steps.Length is < 2 or > 6 || steps.Any(s => s.DelayMs is < 0 or > 1500) ||
            steps.Sum(s => s.DelayMs) > 3000) throw new ArgumentException();
        var commands = steps.Select(step => catalog.FirstOrDefault(x => x.Id == step.Id && x.Steps is null)
            ?? throw new ArgumentException()).ToArray();
        if (input is null && commands.Any(x => x.Keys is not null)) throw new UnauthorizedAccessException();
        for (var i = 0; i < commands.Length; i++)
        {
            if (steps[i].DelayMs > 0) await Task.Delay(steps[i].DelayMs, token);
            token.ThrowIfCancellationRequested();
            if (!enabled()) throw new UnauthorizedAccessException();
            Run(commands[i], input);
        }
    }

    private static void Run(LaunchAction action, RemoteInput? input)
    {
        if (action.Keys is { } keys)
        {
            if (input is null) throw new InvalidOperationException("Input is disabled.");
            input.Shortcut(keys);
        }
        else
        {
            var path = action.Executable!;
            if (!Path.IsPathFullyQualified(path) || !Path.GetExtension(path).Equals(".exe", StringComparison.OrdinalIgnoreCase) || !File.Exists(path))
                throw new InvalidOperationException("Application is unavailable.");
            using var process = Process.Start(new ProcessStartInfo(path) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(path)! });
        }
    }
}
