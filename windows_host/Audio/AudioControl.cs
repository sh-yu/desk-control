using System.Diagnostics;
using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace DeskControl;

internal sealed record AudioState(double Volume, bool Muted, string Device, string DeviceId, AudioApp[] Apps, AudioOutput[] Outputs);
internal sealed record AudioApp(string Id, string Group, string Name, double Volume, bool Muted, double Peak, bool SystemSounds);
internal sealed record AudioOutput(string Id, string Name, double Volume);

internal sealed class AudioControl
{
    private readonly object gate = new();

    public AudioState? Read(bool mixer, bool peaks)
    {
        lock (gate)
        {
            using var enumerator = new MMDeviceEnumerator();
            if (!enumerator.HasDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia)) return null;
            using var device = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            var endpoint = device.AudioEndpointVolume;
            List<AudioApp> apps = [];
            List<AudioOutput> outputs = [];
            if (mixer)
            {
                var sessions = device.AudioSessionManager.Sessions;
                for (var i = 0; i < Math.Min(sessions.Count, 120); i++)
                {
                    using var session = sessions[i];
                    try
                    {
                        if (session.State == AudioSessionState.AudioSessionStateExpired) continue;
                        var processId = session.GetProcessID;
                        var isSystem = session.IsSystemSoundsSession;
                        var name = isSystem ? "System sounds" : session.DisplayName;
                        if (name.StartsWith('@')) name = "";
                        var group = name;
                        if (processId > 0)
                        {
                            try
                            {
                                using var process = Process.GetProcessById((int)processId);
                                group = process.ProcessName;
                                if (string.IsNullOrWhiteSpace(name)) name = process.ProcessName;
                            }
                            catch (ArgumentException) { }
                            catch (InvalidOperationException) { }
                        }
                        var volume = session.SimpleAudioVolume;
                        apps.Add(new(session.GetSessionInstanceIdentifier, group, string.IsNullOrWhiteSpace(name) ? "System sounds" : name,
                            Pct(volume.Volume), volume.Mute, peaks ? Pct(session.AudioMeterInformation.MasterPeakValue) : 0, isSystem));
                    }
                    catch (COMException) { }
                }
                foreach (var output in enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                {
                    using (output)
                        outputs.Add(new(output.ID, output.FriendlyName, Pct(output.AudioEndpointVolume.MasterVolumeLevelScalar)));
                }
            }
            return new(Pct(endpoint.MasterVolumeLevelScalar), endpoint.Mute, device.FriendlyName, device.ID,
                [.. apps.OrderBy(x => x.Name).ThenBy(x => x.Id)], [.. outputs.OrderBy(x => x.Id)]);
        }
    }

    public void Change(string[]? ids, string? outputId, double? volume, bool? mute)
    {
        if (volume is not null && (!double.IsFinite(volume.Value) || volume is < 0 or > 1)) throw new ArgumentException();
        if (ids is not null && (ids.Length is < 1 or > 120 || outputId is not null)) throw new ArgumentException();
        lock (gate)
        {
            using var enumerator = new MMDeviceEnumerator();
            using var device = outputId is null ? enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia) : enumerator.GetDevice(outputId);
            if (device.DataFlow != DataFlow.Render || device.State != DeviceState.Active) throw new ArgumentException();
            if (ids is null)
            {
                var endpoint = device.AudioEndpointVolume;
                if (volume is not null) endpoint.MasterVolumeLevelScalar = (float)volume.Value;
                if (mute is not null) endpoint.Mute = mute.Value;
                return;
            }
            var wanted = ids.ToHashSet();
            var matches = new List<AudioSessionControl>();
            try
            {
                var sessions = device.AudioSessionManager.Sessions;
                for (var i = 0; i < sessions.Count; i++)
                {
                    var session = sessions[i];
                    if (wanted.Remove(session.GetSessionInstanceIdentifier)) matches.Add(session);
                    else session.Dispose();
                }
                if (wanted.Count != 0) throw new InvalidOperationException("Audio session ended.");
                foreach (var session in matches)
                {
                    var level = session.SimpleAudioVolume;
                    if (volume is not null) level.Volume = (float)volume.Value;
                    if (mute is not null) level.Mute = mute.Value;
                }
            }
            finally { foreach (var session in matches) session.Dispose(); }
        }
    }

    public void Select(string id)
    {
        lock (gate)
        {
            using var enumerator = new MMDeviceEnumerator();
            using var device = enumerator.GetDevice(id);
            if (device.DataFlow != DataFlow.Render || device.State != DeviceState.Active) throw new ArgumentException();
            DefaultOutput.Select(id);
        }
    }

    private static double Pct(float value) => Math.Round(value, 3);
}

internal static class DefaultOutput
{
    // Windows 11 compatibility interface. Core Audio has no public default-device setter.
    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPolicyConfig
    {
        void GetMixFormat(); void GetDeviceFormat(); void ResetDeviceFormat(); void SetDeviceFormat();
        void GetProcessingPeriod(); void SetProcessingPeriod(); void GetShareMode(); void SetShareMode();
        void SetPropertyValue(); void GetPropertyValue();
        void SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
    }

    public static void Select(string id)
    {
        var type = Type.GetTypeFromCLSID(new Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9"), true)!;
        var policy = (IPolicyConfig)Activator.CreateInstance(type)!;
        try
        {
            policy.SetDefaultEndpoint(id, 0);
            policy.SetDefaultEndpoint(id, 1);
        }
        finally { Marshal.ReleaseComObject(policy); }
    }
}
