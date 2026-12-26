using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed class CrashAchievementOutbox(string root)
{
    private readonly string _directory = Path.Combine(Path.GetFullPath(root), "achievements-crash-pending-v1");
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    { PropertyNameCaseInsensitive = false, UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow, MaxDepth = 8 };
    internal enum Rejection { Transient, Protocol, MissingEndpoint, Cleanup }
    internal sealed record Retry(int Failures, DateTimeOffset NextAttemptUtc, Rejection Kind);
    // Keep the original v1 integrity input byte-identical when retry data is absent.
    internal sealed record State(CrashObservation? Pending, bool Confirmed,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] Retry? Backoff = null)
    {
        internal bool Valid() => Confirmed ? Pending is null && Backoff is null :
            Pending?.IsValid == true && (Backoff is null ||
                Backoff.Failures is > 0 and < int.MaxValue && Backoff.NextAttemptUtc.Offset == TimeSpan.Zero &&
                Backoff.NextAttemptUtc > DateTimeOffset.MinValue && Enum.IsDefined(Backoff.Kind));
    }
    private sealed record Saved(int SchemaVersion, string OwnerHash, State Crash, string Integrity);
    internal Lease Open(BridgeAccountContext owner)
    {
        if (!owner.IsComplete || new[] { owner.Environment, owner.Authority, owner.Subject }
            .Any(s => s.Length > 2048 || s.Any(char.IsControl))) throw new InvalidDataException();
        var hash = Hash(JsonSerializer.SerializeToUtf8Bytes(new[] { owner.Environment, owner.Authority, owner.Subject }));
        Check(_directory, true); Directory.CreateDirectory(_directory);
        var path = Path.Combine(_directory, hash + ".json");
        Check(path + ".lock", false);
        return new(path, hash, new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None));
    }
    internal sealed class Lease(string path, string hash, FileStream fileLock) : IDisposable
    {
        internal State Read()
        {
            if (!Check(path, false)) return new(null, false);
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (stream.Length is <= 0 or > 8192) throw new InvalidDataException();
            var bytes = new byte[(int)stream.Length]; stream.ReadExactly(bytes);
            using var document = JsonDocument.Parse(bytes);
            Profiles.LocalPersonalProfileStore.RejectDuplicates(document.RootElement);
            var data = JsonSerializer.Deserialize<Saved>(bytes, Json);
            if (data is null || data.SchemaVersion != 1 || data.OwnerHash != hash || data.Crash is null ||
                data.Integrity != Integrity(hash, data.Crash) ||
                !data.Crash.Valid())
                throw new InvalidDataException("Invalid crash outbox.");
            return data.Crash;
        }
        internal void Save(State crash, Func<bool> current)
        {
            if (!crash.Valid()) throw new InvalidDataException();
            _ = Read();
            if (!current()) throw new OperationCanceledException();
            var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                var bytes = JsonSerializer.SerializeToUtf8Bytes(new Saved(1, hash, crash, Integrity(hash, crash)), Json);
                if (bytes.Length > 8192) throw new InvalidDataException("Crash outbox limit.");
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
                { stream.Write(bytes); stream.Flush(true); }
                Check(Path.GetDirectoryName(path)!, true); var exists = Check(path, false);
                if (!current()) throw new OperationCanceledException();
                if (exists) File.Replace(temporary, path, null); else File.Move(temporary, path);
            }
            finally { try { File.Delete(temporary); } catch (IOException) { } }
        }
        public void Dispose() => fileLock.Dispose();
    }
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));
    private static string Integrity(string owner, State crash) =>
        Hash(JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, owner, crash }, Json));
    private static bool Check(string path, bool directory)
    {
        FileAttributes value;
        try { value = File.GetAttributes(path); }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
        if (value.HasFlag(FileAttributes.ReparsePoint) || value.HasFlag(FileAttributes.Directory) != directory) throw new IOException();
        return true;
    }
}
