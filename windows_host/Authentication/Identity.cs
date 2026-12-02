using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;

namespace DeskControl;

[Flags]
internal enum Access
{
    Media = 1, Audio = 2, Mouse = 4, Keyboard = 8, Actions = 16, System = 32, Power = 64,
    Standard = Media | Audio | Mouse | Keyboard | Actions | System
}

internal sealed record Device(string Id, string Name, string Digest, DateTimeOffset Expires, Access Access);

internal sealed class Identity
{
    internal static readonly string DirectoryPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DeskControl");
    private readonly object gate = new();
    private readonly string devicesFile;
    private List<Device> devices;
    private byte[]? pairing;
    private DateTimeOffset pairingExpiry;
    public X509Certificate2 Certificate { get; }
    public string Pin => Certificate.GetCertHashString(HashAlgorithmName.SHA256).ToLowerInvariant();

    public Identity(string? directory = null)
    {
        directory ??= DirectoryPath;
        Directory.CreateDirectory(directory);
        devicesFile = Path.Combine(directory, "devices.json");
        devices = File.Exists(devicesFile)
            ? JsonSerializer.Deserialize<List<Device>>(File.ReadAllBytes(devicesFile)) ?? []
            : [];
        var file = Path.Combine(directory, "identity.dpapi");
        if (!File.Exists(file))
        {
            using var key = RSA.Create(2048);
            var request = new CertificateRequest("CN=Desk Control", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
            request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
            var usages = new OidCollection { new("1.3.6.1.5.5.7.3.1") };
            request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(usages, true));
            using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddMinutes(-5), DateTimeOffset.UtcNow.AddYears(5));
            File.WriteAllBytes(file, ProtectedData.Protect(certificate.Export(X509ContentType.Pfx), null, DataProtectionScope.CurrentUser));
        }
        Certificate = X509CertificateLoader.LoadPkcs12(
            ProtectedData.Unprotect(File.ReadAllBytes(file), null, DataProtectionScope.CurrentUser), null);
    }

    public string OpenPairing()
    {
        lock (gate)
        {
            pairing = RandomNumberGenerator.GetBytes(24);
            pairingExpiry = DateTimeOffset.UtcNow.AddMinutes(2);
            return Convert.ToHexStringLower(pairing);
        }
    }

    public void ClosePairing()
    {
        lock (gate) pairing = null;
    }

    public bool ConsumePairing(string code)
    {
        if (code.Length != 48) return false;
        byte[] submitted;
        try { submitted = Convert.FromHexString(code); } catch (FormatException) { return false; }
        lock (gate)
        {
            if (pairing is null || pairingExpiry <= DateTimeOffset.UtcNow ||
                !CryptographicOperations.FixedTimeEquals(pairing, submitted)) return false;
            pairing = null;
            return true;
        }
    }

    public (Device Device, string Token) Register(string name, Access access)
    {
        var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32));
        var device = new Device(Guid.NewGuid().ToString("N"), name, Convert.ToHexStringLower(Digest(token)),
            DateTimeOffset.UtcNow.AddDays(90), access);
        lock (gate) Save([.. devices.Where(x => x.Expires > DateTimeOffset.UtcNow), device]);
        return (device, token);
    }

    public Device? Authenticate(string token)
    {
        if (token.Length != 64) return null;
        var digest = Digest(token);
        lock (gate) return devices.FirstOrDefault(x => x.Expires > DateTimeOffset.UtcNow &&
            CryptographicOperations.FixedTimeEquals(Convert.FromHexString(x.Digest), digest));
    }

    public bool IsCurrent(Device device)
    {
        lock (gate) return devices.Contains(device) && device.Expires > DateTimeOffset.UtcNow;
    }

    public Device[] List()
    {
        lock (gate) return [.. devices];
    }

    public void Update(string id, Access? access)
    {
        lock (gate) Save(access is null ? devices.Where(x => x.Id != id).ToList()
            : devices.Select(x => x.Id == id ? x with { Access = access.Value } : x).ToList());
    }

    private void Save(List<Device> updated)
    {
        var pending = devicesFile + ".new";
        File.WriteAllBytes(pending, JsonSerializer.SerializeToUtf8Bytes(updated));
        File.Move(pending, devicesFile, true);
        devices = updated;
    }

    private static byte[] Digest(string token) => SHA256.HashData(System.Text.Encoding.ASCII.GetBytes(token));
}
