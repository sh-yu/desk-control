using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.Win32;
using QRCoder;

namespace DeskControl;

internal sealed class TrayHost : ApplicationContext
{
    private readonly Control ui = new();
    private readonly NotifyIcon icon;
    private readonly Identity identity = new();
    private readonly ActionCatalog actions = new();
    private readonly CancellationTokenSource stopper = new();
    private readonly ControlServer server;
    private readonly WebApplication app;
    private readonly Task bridgeTask;
    private readonly Discovery discovery;
    private Form? pairing;
    private const int Port = 47831;

    public TrayHost()
    {
        _ = ui.Handle;
        var bridge = new ExtensionBridge();
        var music = new Music(bridge);
        server = new(identity, music, new AudioControl(), actions, Port, Approve);
        app = server.Start(stopper.Token).GetAwaiter().GetResult();
        bridgeTask = bridge.Listen(music.AddArt, stopper.Token);
        discovery = new Discovery(identity.Pin, Port);
        var menu = new ContextMenuStrip();
        menu.Items.Add("DESK CONTROL · " + Environment.MachineName).Enabled = false;
        menu.Items.Add("새 기기 페어링 / Pair device", null, (_, _) => ShowPairing());
        menu.Items.Add("등록된 기기 / Devices", null, (_, _) => ShowDevices());
        menu.Items.Add("프로그램 등록 / Register program", null, (_, _) => RegisterProgram());
        menu.Items.Add("매크로 등록 / Register macro", null, (_, _) => RegisterMacro());
        var input = new ToolStripMenuItem("원격 입력 / Remote input") { CheckOnClick = true, Checked = true };
        input.CheckedChanged += (_, _) => server.InputEnabled = input.Checked;
        menu.Items.Add(input);
        var execute = new ToolStripMenuItem("등록 액션 / Registered actions") { CheckOnClick = true, Checked = true };
        execute.CheckedChanged += (_, _) => server.ActionsEnabled = execute.Checked;
        menu.Items.Add(execute);
        var startup = new ToolStripMenuItem("로그인 시 시작 / Start at sign-in") { CheckOnClick = true, Checked = IsStartupEnabled() };
        startup.Click += (_, _) =>
        {
            using var key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
            if (startup.Checked) key.SetValue("DeskControl", "\"" + Environment.ProcessPath + "\"");
            else key.DeleteValue("DeskControl", false);
        };
        menu.Items.Add(startup);
        menu.Items.Add("종료 / Exit", null, (_, _) => ExitThread());
        icon = new() { Text = "DESK CONTROL", Icon = SystemIcons.Application, ContextMenuStrip = menu, Visible = true };
        icon.DoubleClick += (_, _) => ShowPairing();
    }

    private static bool IsStartupEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run");
        return key?.GetValue("DeskControl") is string;
    }

    private void RegisterProgram()
    {
        using var dialog = new OpenFileDialog { Filter = "Windows programs (*.exe)|*.exe", CheckFileExists = true };
        if (dialog.ShowDialog() == DialogResult.OK)
        {
            try
            {
                actions.Register(dialog.FileName);
                MessageBox.Show("Registered. Reopen the Actions tab to refresh the list.", "DESK CONTROL");
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
            { MessageBox.Show("Windows could not register this program.", "DESK CONTROL"); }
        }
    }

    private void RegisterMacro()
    {
        using var form = Window("매크로 등록 / Register macro", 530, 420);
        LaunchAction[] candidates = [new("", "—", null, null), .. actions.List().Where(x => x.Steps is null)];
        var rows = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(16), ColumnCount = 2, RowCount = 9 };
        rows.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 76));
        rows.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 24));
        var name = new TextBox { Dock = DockStyle.Fill, PlaceholderText = "매크로 이름 / Macro name", MaxLength = 64 };
        rows.Controls.Add(name, 0, 0);
        rows.SetColumnSpan(name, 2);
        rows.Controls.Add(new Label { Text = "액션 / Action", AutoSize = true }, 0, 1);
        rows.Controls.Add(new Label { Text = "지연 / Delay (ms)", AutoSize = true }, 1, 1);
        var selectors = new ComboBox[6];
        var delays = new NumericUpDown[6];
        for (var i = 0; i < selectors.Length; i++)
        {
            var combo = selectors[i] = new() { Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList, DisplayMember = nameof(LaunchAction.Name) };
            combo.Items.AddRange(candidates);
            combo.SelectedIndex = 0;
            var delay = delays[i] = new() { Dock = DockStyle.Fill, Maximum = 1500, Increment = 50 };
            rows.Controls.Add(combo, 0, i + 2);
            rows.Controls.Add(delay, 1, i + 2);
        }
        var save = new Button { Text = "등록 / Register", AutoSize = true };
        save.Click += (_, _) =>
        {
            try
            {
                var steps = selectors.Select((selector, i) => new MacroStep(((LaunchAction)selector.SelectedItem!).Id, (int)delays[i].Value))
                    .Where(x => x.Id.Length > 0).ToArray();
                actions.RegisterMacro(name.Text, steps);
                form.Close();
            }
            catch (ArgumentException)
            { MessageBox.Show("이름과 2~6개 액션을 선택하세요. 총 지연은 3초 이하여야 합니다.", "DESK CONTROL"); }
            catch (IOException) { MessageBox.Show("The macro could not be saved.", "DESK CONTROL"); }
        };
        rows.Controls.Add(save, 0, 8);
        form.Controls.Add(rows);
        form.ShowDialog();
    }

    private void ShowPairing()
    {
        pairing?.Close();
        var form = Window("기기 페어링 / Pair device", 550, 390);
        pairing = form;
        var addresses = ControlServer.Interfaces().Select(x => x.Address.ToString()).Distinct().ToArray();
        if (addresses.Length == 0) addresses = ["127.0.0.1"];
        var picker = new ComboBox { Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList };
        picker.Items.AddRange(addresses);
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(16), RowCount = 5, ColumnCount = 1 };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 32));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 36));
        layout.Controls.Add(new Label { Text = "Android 앱에서 QR을 스캔한 뒤 PC에서 승인하세요.", Dock = DockStyle.Fill }, 0, 0);
        layout.Controls.Add(picker, 0, 1);
        var picture = new PictureBox { Dock = DockStyle.Fill, SizeMode = PictureBoxSizeMode.Zoom };
        layout.Controls.Add(picture, 0, 2);
        var value = new TextBox { ReadOnly = true, Dock = DockStyle.Fill, Multiline = true, WordWrap = true };
        layout.Controls.Add(value, 0, 3);
        var renew = new Button { Text = "새 코드 / New code", Dock = DockStyle.Fill };
        layout.Controls.Add(renew, 0, 4);
        form.Controls.Add(layout);
        void Refresh()
        {
            var address = (string)picker.SelectedItem!;
            value.Text = "deskcontrol:" + Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(new
            {
                host = address, port = Port, pin = identity.Pin, code = identity.OpenPairing()
            }));
            using var factory = new QRCodeGenerator();
            using var data = factory.CreateQrCode(value.Text, QRCodeGenerator.ECCLevel.M);
            using var code = new PngByteQRCode(data);
            using var bytes = new MemoryStream(code.GetGraphic(6));
            using var image = Image.FromStream(bytes);
            picture.Image?.Dispose();
            picture.Image = new Bitmap(image);
        }
        renew.Click += (_, _) => Refresh();
        picker.SelectedIndexChanged += (_, _) => Refresh();
        picker.SelectedIndex = 0;
        form.FormClosed += (_, _) =>
        {
            picture.Image?.Dispose();
            identity.ClosePairing();
            pairing = null;
        };
        form.Show();
    }

    private async Task<Access?> Approve(string name, CancellationToken token)
    {
        return await ui.InvokeAsync<Access?>(() =>
        {
            if (token.IsCancellationRequested || pairing is null || pairing.IsDisposed) return null;
            using var request = Window("페어링 승인 / Approve pairing", 390, 380);
            request.TopMost = true;
            var result = PermissionDialog(request, name + " · 연결 요청 / Connection request", Access.Standard, token);
            return result;
        }, token);
    }

    private void ShowDevices()
    {
        using var form = Window("등록된 기기 / Devices", 500, 300);
        var list = new ListBox { Dock = DockStyle.Fill, DisplayMember = nameof(Device.Name) };
        var bottom = new FlowLayoutPanel { Dock = DockStyle.Bottom, Height = 52, Padding = new Padding(8) };
        var edit = new Button { Text = "권한 / Permissions", AutoSize = true };
        var drop = new Button { Text = "연결 해제 / Disconnect", AutoSize = true };
        var forget = new Button { Text = "철회 / Revoke", AutoSize = true };
        bottom.Controls.AddRange([edit, drop, forget]);
        form.Controls.Add(list);
        form.Controls.Add(bottom);
        void LoadDevices()
        {
            list.Items.Clear();
            list.Items.AddRange(identity.List());
        }
        edit.Click += (_, _) =>
        {
            if (list.SelectedItem is not Device device) return;
            using var editForm = Window("권한 / Permissions", 390, 380);
            if (PermissionDialog(editForm, device.Name, device.Access, CancellationToken.None) is not { } access) return;
            identity.Update(device.Id, access);
            server.Disconnect(device.Id);
            LoadDevices();
        };
        drop.Click += (_, _) =>
        {
            if (list.SelectedItem is Device device) server.Disconnect(device.Id);
        };
        forget.Click += (_, _) =>
        {
            if (list.SelectedItem is not Device device) return;
            identity.Update(device.Id, null);
            server.Disconnect(device.Id);
            LoadDevices();
        };
        LoadDevices();
        form.ShowDialog();
    }

    private static Access? PermissionDialog(Form dialog, string name, Access initial, CancellationToken token)
    {
        var options = new[] { Access.Media, Access.Audio, Access.Mouse, Access.Keyboard, Access.Actions, Access.System, Access.Power };
        var labels = new[] { "음악 / Music", "오디오 / Audio", "마우스 / Mouse", "키보드 / Keyboard",
            "액션 / Actions", "시스템 상태 / System", "전원 / Power" };
        var panel = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, Padding = new Padding(14), WrapContents = false };
        panel.Controls.Add(new Label { Text = name, AutoSize = true, MaximumSize = new Size(340, 0), UseMnemonic = false });
        var fields = options.Select((x, i) => new CheckBox { Text = labels[i], Checked = initial.HasFlag(x), AutoSize = true }).ToArray();
        panel.Controls.AddRange(fields);
        var save = new Button { Text = "승인 / Approve", AutoSize = true, DialogResult = DialogResult.OK };
        var deny = new Button { Text = "취소 / Cancel", AutoSize = true, DialogResult = DialogResult.Cancel };
        var buttons = new FlowLayoutPanel { Width = 350, Height = 44 };
        buttons.Controls.AddRange([save, deny]);
        panel.Controls.Add(buttons);
        dialog.Controls.Add(panel);
        dialog.AcceptButton = save;
        dialog.CancelButton = deny;
        using var timer = new System.Windows.Forms.Timer { Interval = 250, Enabled = token.CanBeCanceled };
        timer.Tick += (_, _) => { if (token.IsCancellationRequested) dialog.Close(); };
        if (dialog.ShowDialog() != DialogResult.OK || token.IsCancellationRequested) return null;
        return options.Where((_, i) => fields[i].Checked).Aggregate((Access)0, (a, b) => a | b);
    }

    private static Form Window(string title, int width, int height) => new()
    {
        Text = title, Width = width, Height = height, StartPosition = FormStartPosition.CenterScreen,
        FormBorderStyle = FormBorderStyle.FixedDialog, MinimizeBox = false, MaximizeBox = false,
        AutoScaleMode = AutoScaleMode.Dpi
    };

    protected override void ExitThreadCore()
    {
        pairing?.Close();
        icon.Visible = false;
        stopper.Cancel();
        using var time = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        try
        {
            app.StopAsync(time.Token).GetAwaiter().GetResult();
            bridgeTask.WaitAsync(time.Token).GetAwaiter().GetResult();
        }
        catch (OperationCanceledException) { }
        base.ExitThreadCore();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            icon.Dispose();
            discovery.Dispose();
            ui.Dispose();
            app.DisposeAsync().AsTask().GetAwaiter().GetResult();
            identity.Certificate.Dispose();
            stopper.Dispose();
        }
        base.Dispose(disposing);
    }
}
