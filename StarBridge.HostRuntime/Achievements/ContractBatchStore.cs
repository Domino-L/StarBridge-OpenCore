using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.ContractAchievementStore;

namespace StarBridge.HostRuntime.Achievements;

// Only the contract projection survives. Never persist FleetEvent.SourceLine,
// player identifiers, the observed handle or raw account context.
internal sealed class ContractBatchStore(ContractAchievementStore store)
{
    internal const int MaxEvents = 512, MaxBytes = 2 * 1024 * 1024;
    internal sealed record Evidence(FleetEventType Type, DateTimeOffset At, ContractLogEvidence? Data)
    {
        internal static Evidence From(FleetEvent e) => new(e.Type, e.Timestamp!.Value,
            e.Contract is { } data ? data with { PlayerId = null,
                Text = e.Type == FleetEventType.ContractAccepted ? null : data.Text } : null);
        internal FleetEvent Restore() => new(Type, "LocalPlayer", Timestamp: At, Contract: Data);
    }
    internal sealed record Batch(string Owner, long Generation, string HandleHash, DateTimeOffset Since,
        bool Covered, long Revision, DateTimeOffset? GapThrough, Evidence[] Events, bool Truncated = false);
    private sealed record Saved(int Version, Batch Batch, string Integrity);
    private static string Digest(Batch batch) =>
        Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(batch)));
    private static void Report(string code) => IdentityGateJournal.Event("contract-held", "code=" + code);
    private static FileStream Lock(string path)
    {
        CheckTree(path + ".lock");
        return new(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    // On first resolution (including a fresh Host), invalidate earlier owners
    // even when they never log in again. Only visit this store's hash files.
    internal bool DiscardOthers(BridgeAccountContext? owner)
    {
        var directory = store.HeldDirectory;
        CheckTree(directory);
        if (!Directory.Exists(directory)) return false;
        var found = false;
        var keep = owner is { IsComplete: true } ? OwnerHash(owner) : null;
        foreach (var path in Directory.EnumerateFiles(directory, "*.json"))
        {
            var name = Path.GetFileNameWithoutExtension(path);
            if (name == keep) { found = true; continue; }
            if (name.Length != 64 || !name.All(Uri.IsHexDigit)) continue;
            using var gate = Lock(path);
            CheckTree(path);
            if (File.Exists(path)) { File.Delete(path); Report("owner"); }
        }
        return found;
    }

    internal Lease Open(BridgeAccountContext owner)
    {
        if (!owner.IsComplete) throw new InvalidDataException();
        CheckTree(store.HeldDirectory);
        Directory.CreateDirectory(store.HeldDirectory);
        var key = OwnerHash(owner);
        var path = Path.Combine(store.HeldDirectory, key + ".json");
        return new(path, key, Lock(path));
    }

    internal sealed class Lease(string path, string key, FileStream gate) : IDisposable
    {
        public void Dispose() => gate.Dispose();
        internal void Clear(string? reason = null)
        {
            CheckTree(path);
            if (!File.Exists(path)) return;
            File.Delete(path);
            if (reason != null) Report(reason);
        }

        internal Batch? Read(long generation, DateTimeOffset now)
        {
            CheckTree(path);
            if (!File.Exists(path)) return null;
            Batch batch;
            try
            {
                using var stream = File.OpenRead(path);
                if (stream.Length is <= 0 or > MaxBytes) throw new InvalidDataException();
                using var doc = JsonDocument.Parse(stream);
                Profiles.LocalPersonalProfileStore.RejectDuplicates(doc.RootElement);
                var saved = doc.Deserialize<Saved>();
                if (saved is not { Version: 1, Batch: { } value } || value.Owner != key ||
                    value.HandleHash is not { Length: 64 } || value.Events is not { Length: > 0 and <= MaxEvents } ||
                    value.Events.Any(e => e == null || !Enum.IsDefined(e.Type) || e.At.Offset != TimeSpan.Zero ||
                        e.Data?.PlayerId != null) || saved.Integrity != Digest(value)) throw new InvalidDataException();
                batch = value;
            }
            catch (Exception error) when (error is InvalidDataException or JsonException or FormatException or OverflowException)
            {
                Clear("corrupt");
                return null;
            }
            if (batch.Generation != generation) Clear("generation");
            else if (now < batch.Since || now - batch.Since >= TimeSpan.FromMinutes(30)) Clear("expired");
            else return batch;
            return null;
        }

        internal Batch? Save(Batch batch, Func<bool> current)
        {
            if (batch.Owner != key || !current()) throw new OperationCanceledException();
            // Exact envelope size, including UTF-8 escaping and digest. Search
            // suffixes so one large objective cannot force quadratic trimming.
            var events = batch.Events;
            var low = 1;
            var high = Math.Min(events.Length, MaxEvents);
            byte[]? bytes = null;
            Batch? kept = null;
            var count = high;
            while (low <= high)
            {
                var truncated = batch.Truncated || count < events.Length;
                var candidate = batch with { Events = events[^count..], Covered = batch.Covered && !truncated,
                    Truncated = truncated };
                var encoded = JsonSerializer.SerializeToUtf8Bytes(new Saved(1, candidate, Digest(candidate)));
                if (encoded.Length > MaxBytes) high = count - 1;
                else { kept = candidate; bytes = encoded; low = count + 1; }
                count = (low + high) / 2;
            }
            if (bytes == null) { Clear(); Report("truncated"); return null; }
            var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
                { stream.Write(bytes); stream.Flush(true); }
                CheckTree(path);
                if (!current() || !StoreFileCommit.Replace(temp, path, current, "Held contract commit timed out."))
                    throw new OperationCanceledException();
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
            if (kept!.Events.Length < events.Length) Report("truncated");
            return kept;
        }
    }
}
