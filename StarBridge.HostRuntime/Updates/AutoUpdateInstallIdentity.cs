using System.Security.Cryptography;
using System.Text;

namespace StarBridge.HostRuntime.Updates;

internal static class AutoUpdateInstallIdentity
{
    private const string Name = "install-id";
    private static readonly object Gate = new();
    private static readonly Dictionary<string, string> UnpersistedIds = new(StringComparer.OrdinalIgnoreCase);

    internal static string ReadOrCreate(string dataRoot)
    {
        lock (Gate)
        {
            var cachePath = Path.GetFullPath(dataRoot);
            try
            {
                var persisted = ReadOrCreateChecked(cachePath, AutoUpdateDiagnostics.Write);
                UnpersistedIds.Remove(cachePath);
                return persisted;
            }
            catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error))
            {
                if (UnpersistedIds.TryGetValue(cachePath, out var cached)) return cached;
                var generated = Generate();
                UnpersistedIds.Add(cachePath, generated);
                return generated;
            }
        }
    }

    internal static string ReadOrCreateChecked(string dataRoot, Action<string> diagnostic)
    {
        lock (Gate)
        {
            var directories = AutoUpdateDirectories.Open(Path.GetFullPath(dataRoot), create: true)!;
            var directory = directories.Root;
            using var writer = AutoUpdateStore.LockMetadata(directory);
            var existing = Read(directory);
            if (existing is not null) return existing;
            var generated = Generate();
            AutoUpdateStore.ReplaceMetadata(directory, Name, stream => stream.Write(Encoding.ASCII.GetBytes(generated)), diagnostic);
            return generated;
        }
    }

    private static string Generate() => Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();

    private static string? Read(AutoUpdateDirectory directory)
    {
        using var file = AutoUpdateStore.OpenMetadata(directory, Name);
        if (file is null) return null;
        Span<byte> bytes = stackalloc byte[33];
        if (file.Stream.ReadAtLeast(bytes, bytes.Length, throwOnEndOfStream: false) != 32) return null;
        var value = Encoding.ASCII.GetString(bytes[..32]);
        return FlutterUpdateChannelRelease.IsLowerHex(value, 32) ? value : null;
    }
}
