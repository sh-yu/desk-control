using System.Runtime.InteropServices;

namespace DeskControl;

internal sealed partial class RemoteInput : IDisposable
{
    private readonly HashSet<int> heldButtons = [];
    private readonly HashSet<int> heldKeys = [];
    private static readonly uint[] Down = [2, 8, 32];
    private static readonly uint[] Up = [4, 16, 64];

    public void Move(int x, int y) => Emit(Mouse(x, y, 1));
    public void Scroll(int x, int y)
    {
        if (y != 0) Emit(Mouse(0, 0, 0x800, y));
        if (x != 0) Emit(Mouse(0, 0, 0x1000, x));
    }

    public void Zoom(int step)
    {
        var alreadyHeld = heldKeys.Contains(17);
        if (!alreadyHeld) Key(17, true);
        try { Scroll(0, step); }
        finally { if (!alreadyHeld) Key(17, false); }
    }

    public void Button(int button, bool down)
    {
        if (button is < 0 or > 2) throw new ArgumentException();
        if (down == heldButtons.Contains(button)) return;
        Emit(Mouse(0, 0, down ? Down[button] : Up[button]));
        if (down) heldButtons.Add(button);
        else heldButtons.Remove(button);
    }

    public void Click(int button)
    {
        if (heldButtons.Contains(button)) return;
        Button(button, true);
        Button(button, false);
    }

    public void Key(int key, bool down)
    {
        if (!Allowed(key)) throw new ArgumentException();
        if (down == heldKeys.Contains(key)) return;
        Emit(Keyboard((ushort)key, 0, (down ? 0u : 2u) | (Extended(key) ? 1u : 0u)));
        if (down) heldKeys.Add(key);
        else heldKeys.Remove(key);
    }

    public void Shortcut(int[] keys)
    {
        if (keys.Length is < 1 or > 4 || keys.Distinct().Count() != keys.Length || !keys.All(Allowed)) throw new ArgumentException();
        var pressed = new List<int>();
        try
        {
            foreach (var key in keys)
            {
                if (heldKeys.Contains(key)) continue;
                Key(key, true);
                pressed.Add(key);
            }
        }
        finally
        {
            for (var i = pressed.Count - 1; i >= 0; i--) Key(pressed[i], false);
        }
    }

    public void Text(string text, int erase)
    {
        if (text.Length > 1024 || erase is < 0 or > 128 ||
            text.Any(c => char.IsControl(c) && c is not ('\n' or '\t')) ||
            text.Length > 0 && heldKeys.Overlaps([0x10, 0x11, 0x12, 0x5b, 0x5c])) throw new ArgumentException();
        for (var i = 0; i < erase; i++) Shortcut([8]);
        foreach (var unit in text)
        {
            if (unit == '\n') Shortcut([13]);
            else if (unit == '\t') Shortcut([9]);
            else Emit(Keyboard(0, unit, 4), Keyboard(0, unit, 6));
        }
    }

    public void ReleaseMouse()
    {
        foreach (var button in heldButtons.ToArray())
            try { Button(button, false); } catch (InvalidOperationException) { }
    }

    public void ReleaseKeyboard()
    {
        foreach (var key in heldKeys.ToArray())
            try { Key(key, false); } catch (InvalidOperationException) { }
    }

    public void Dispose()
    {
        ReleaseMouse();
        ReleaseKeyboard();
    }

    private static bool Allowed(int key) => key is 8 or 9 or 13 or 16 or 17 or 18 or 19 or 20 or 21 or 27
        or >= 32 and <= 40 or 44 or 45 or 46 or >= 48 and <= 57 or >= 65 and <= 90
        or >= 91 and <= 93 or >= 96 and <= 123 or >= 166 and <= 179 or >= 186 and <= 192 or >= 219 and <= 222;
    private static bool Extended(int key) => key is >= 33 and <= 40 or 44 or 45 or 46 or 91 or 92 or 93 or 111 or >= 166 and <= 179;

    private static Input Mouse(int x, int y, uint flags, int data = 0) =>
        new() { Union = new() { Mouse = new() { X = x, Y = y, Flags = flags, Data = unchecked((uint)data) } } };
    private static Input Keyboard(ushort key, ushort scan, uint flags) =>
        new() { Type = 1, Union = new() { Keyboard = new() { Key = key, Scan = scan, Flags = flags } } };

    private static void Emit(params Input[] inputs)
    {
        if (SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Input>()) != inputs.Length)
            throw new InvalidOperationException("Windows rejected input.");
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, [In] Input[] inputs, int size);

    [StructLayout(LayoutKind.Sequential)] private struct Input { public uint Type; public InputUnion Union; }
    [StructLayout(LayoutKind.Explicit)] private struct InputUnion
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Keyboard;
    }
    [StructLayout(LayoutKind.Sequential)] private struct MouseInput { public int X, Y; public uint Data, Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Sequential)] private struct KeyboardInput { public ushort Key, Scan; public uint Flags, Time; public nint Extra; }
}
