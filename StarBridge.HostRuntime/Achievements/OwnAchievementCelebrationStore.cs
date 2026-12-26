using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed class OwnAchievementCelebrationStore(string root) : IAchievementCelebrationReceiptStore
{
    private const string ReceiptPrefix = "own:";
    private const int MaximumEntries = 4096;
    private const int MaximumBytes = 1024 * 1024;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly string _directory = Path.Combine(Path.GetFullPath(root), "own-achievement-celebrations-v1");

    internal sealed record PendingAward(string Key, DateTimeOffset EarnedAt);
    internal sealed record State(bool Baseline, string[] Seen, PendingAward[] Pending);

    internal static string Key(string id, int rank) => rank == 0 ? id : $"{id}-{rank}";
    internal static string Receipt(string key) => ReceiptPrefix + key;

    internal static (string Id, int Rank)? Card(string key)
    {
        if (key == FirstEntryAchievementPolicy.Id || JourneyAchievementPolicy.IsAward(key) || CollectionAchievementPolicy.IsAward(key) || ContractAchievementPolicy.IsAward(key))
            return (key, 0);
        if (key.Length >= 3 && key[^2] == '-' && key[^1] is >= '1' and <= '5' &&
            HangarAchievementPolicy.Ids.Contains(key[..^2], StringComparer.Ordinal))
            return (key[..^2], key[^1] - '0');
        return null;
    }

    internal State Read(BridgeAccountContext owner)
    {
        using var lease = Open(owner, attempts: 4);
        return lease.Read();
    }

    // Preserve already pending lower tiers from earlier receipts. Only tiers
    // in this same grant are coalesced by the producer.
    internal bool RecordEarned(BridgeAccountContext owner, PendingAward award, IReadOnlyList<string> lowerTiers, Func<bool> current)
    {
        using var lease = Open(owner);
        var state = lease.Read();
        var pendingKeys = state.Pending.Select(p => p.Key).ToHashSet(StringComparer.Ordinal);
        var seen = state.Seen.ToHashSet(StringComparer.Ordinal);
        foreach (var key in lowerTiers)
            if (!pendingKeys.Contains(key)) seen.Add(key);
        var unshown = !seen.Contains(award.Key);
        var pending = unshown && pendingKeys.Add(award.Key) ? [.. state.Pending, award] : state.Pending;
        if (seen.Count != state.Seen.Length || pending.Length != state.Pending.Length)
            lease.Save(new(state.Baseline, seen.Order(StringComparer.Ordinal).ToArray(), pending), current);
        return unshown;
    }

    internal PendingAward[] ObserveConfirmed(BridgeAccountContext owner, AchievementSnapshot snapshot, Func<bool> current)
    {
        snapshot.Validate();
        using var lease = Open(owner);
        var state = lease.Read();
        var seen = state.Seen.ToHashSet(StringComparer.Ordinal);
        var pending = state.Pending.ToDictionary(p => p.Key, StringComparer.Ordinal);
        var added = new List<PendingAward>();
        foreach (var (key, at) in snapshot.EarnedAt)
        {
            if (seen.Contains(key) || pending.ContainsKey(key)) continue;
            if (state.Baseline && Card(key) is not null) { var award = new PendingAward(key, at.ToUniversalTime()); pending.Add(key, award); added.Add(award); }
            else seen.Add(key);
        }
        // A lost multi-tier receipt reaches us only through reconciliation (R1 P2-1).
        // Tiers of one series added now with the same grant time are one grant:
        // keep the highest pending and record the lower ones as seen. Tiers that
        // were already pending from an earlier, separate grant are left alone.
        foreach (var grant in added.Where(a => Card(a.Key) is { Rank: > 0 })
                     .GroupBy(a => (Card(a.Key)!.Value.Id, a.EarnedAt)).Where(g => g.Count() > 1))
            foreach (var lower in grant.OrderByDescending(a => Card(a.Key)!.Value.Rank).Skip(1))
            { pending.Remove(lower.Key); seen.Add(lower.Key); }
        if (!state.Baseline || seen.Count != state.Seen.Length || pending.Count != state.Pending.Length)
            lease.Save(new(true, seen.Order(StringComparer.Ordinal).ToArray(), pending.Values.ToArray()), current);
        return pending.Values.ToArray();
    }

    bool IAchievementCelebrationReceiptStore.CanAdmit(BridgeAccountContext owner, IReadOnlyCollection<string> receipts, Func<bool> current)
    {
        if (!current()) return false;
        return Read(owner).Pending.Any(p => receipts.Contains(Receipt(p.Key), StringComparer.Ordinal)) && current();
    }

    void IAchievementCelebrationReceiptStore.MarkPresented(BridgeAccountContext owner, IReadOnlyCollection<string> receipts, Func<bool> current)
    {
        using var lease = Open(owner, attempts: 4);
        var state = lease.Read();
        var seen = state.Seen.ToHashSet(StringComparer.Ordinal);
        foreach (var receipt in receipts)
            if (receipt.StartsWith(ReceiptPrefix, StringComparison.Ordinal) && Card(receipt[ReceiptPrefix.Length..]) is not null)
                seen.Add(receipt[ReceiptPrefix.Length..]);
        if (seen.Count != state.Seen.Length)
            lease.Save(state with
            {
                Seen = seen.Order(StringComparer.Ordinal).ToArray(),
                Pending = state.Pending.Where(p => !seen.Contains(p.Key)).ToArray()
            }, current);
    }

    internal static bool IsStorageError(Exception error) =>
        error is IOException or UnauthorizedAccessException or InvalidDataException or JsonException;

    private Lease Open(BridgeAccountContext owner, int attempts = 40)
    {
        if (!owner.IsComplete) throw new InvalidDataException();
        var hash = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
            new[] { owner.Environment, owner.Authority, owner.Subject })));
        Check(_directory, directory: true);
        Directory.CreateDirectory(_directory);
        var path = Path.Combine(_directory, hash + ".json");
        Check(path + ".lock", directory: false);
        for (var attempt = 0; ; attempt++)
        {
            try { return new(path, new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None)); }
            catch (IOException error) when (error.HResult == unchecked((int)0x80070020) && attempt < attempts) { Thread.Sleep(25); }
        }
    }

    private sealed class Lease(string path, FileStream fileLock) : IDisposable
    {
        internal State Read()
        {
            if (!Check(path, directory: false)) return new(false, [], []);
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (stream.Length is <= 0 or > MaximumBytes) throw new InvalidDataException();
            var bytes = new byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            using var document = JsonDocument.Parse(bytes);
            Profiles.LocalPersonalProfileStore.RejectDuplicates(document.RootElement);
            if (document.RootElement.ValueKind != JsonValueKind.Object ||
                !document.RootElement.TryGetProperty("baseline", out _))
                throw new InvalidDataException();
            var state = JsonSerializer.Deserialize<State>(bytes, Json);
            Validate(state);
            return state!;
        }

        internal void Save(State state, Func<bool> current)
        {
            _ = Read();
            Validate(state);
            var bytes = JsonSerializer.SerializeToUtf8Bytes(state, Json);
            if (bytes.Length > MaximumBytes) throw new InvalidDataException();
            var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                if (!current()) throw new OperationCanceledException();
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
                {
                    stream.Write(bytes);
                    stream.Flush(true);
                }
                Check(Path.GetDirectoryName(path)!, directory: true);
                var exists = Check(path, directory: false);
                if (!current()) throw new OperationCanceledException();
                if (exists) File.Replace(temporary, path, null);
                else File.Move(temporary, path);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
        }

        private static void Validate(State? state)
        {
            if (state?.Seen is null || state.Pending is null ||
                state.Seen.Length + state.Pending.Length > MaximumEntries) throw new InvalidDataException();
            var keys = new HashSet<string>(StringComparer.Ordinal);
            foreach (var key in state.Seen)
                if (key is not { Length: >= 1 and <= 64 } ||
                    key.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-') || !keys.Add(key)) throw new InvalidDataException();
            foreach (var pending in state.Pending)
                if (pending is null || pending.Key is not { Length: >= 1 and <= 64 } || Card(pending.Key) is null ||
                    pending.EarnedAt.Offset != TimeSpan.Zero || pending.EarnedAt <= DateTimeOffset.UnixEpoch ||
                    !keys.Add(pending.Key)) throw new InvalidDataException();
        }

        public void Dispose() => fileLock.Dispose();
    }

    private static bool Check(string path, bool directory)
    {
        FileAttributes attributes;
        try { attributes = File.GetAttributes(path); }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
        if (attributes.HasFlag(FileAttributes.ReparsePoint) || attributes.HasFlag(FileAttributes.Directory) != directory)
            throw new IOException();
        return true;
    }
}
