using System.Collections.Concurrent;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Notifications;

internal sealed record PointsCreditEntry(
    [property: JsonRequired] long EntryId,
    [property: JsonRequired] string Kind,
    [property: JsonRequired] string SourceKey,
    [property: JsonRequired] long Delta,
    [property: JsonRequired] long BalanceAfter,
    [property: JsonRequired] DateTimeOffset CreatedAt);

internal sealed class PointsCreditNotices(string dataRoot, TimeProvider? time = null)
{
    internal const int Limit = 50;
    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(5);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly ConcurrentDictionary<string, RefreshLane> _lanes = new();

    private sealed record Snapshot(
        [property: JsonRequired] long LastSeenEntryId,
        [property: JsonRequired] PointsCreditEntry[] Entries);

    private sealed class RefreshLane
    {
        public SemaphoreSlim Gate { get; } = new(1);
        public (long Generation, DateTimeOffset At)? LastRefresh { get; set; }
    }

    internal string FileFor(BridgeAccountContext owner)
    {
        if (!owner.IsComplete) throw new InvalidDataException();
        var hash = SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new[]
        {
            owner.Environment.ToUpperInvariant(), owner.Authority.ToUpperInvariant(), owner.Subject
        }));
        return Path.Combine(dataRoot, "points-credit-v1", Convert.ToHexString(hash).ToLowerInvariant() + ".json");
    }

    internal PointsCreditEntry[] Read(BridgeAccountContext owner)
    {
        var snapshot = ReadFile(FileFor(owner));
        return snapshot is null ? [] : Retain(snapshot.Entries);
    }

    internal async Task RefreshAsync(BridgeAccountContext owner, long generation, bool poll,
        Func<CancellationToken, Task<JsonElement>> readEntries, Func<bool> current,
        Action<long, bool> publish, CancellationToken token)
    {
        var path = FileFor(owner);
        var lane = _lanes.GetOrAdd(path, static _ => new());
        try
        {
            await lane.Gate.WaitAsync(token).ConfigureAwait(false);
            try
            {
                bool Current() => !token.IsCancellationRequested && current();
                if (!Current() ||
                    poll && lane.LastRefresh is { } last && last.Generation == generation &&
                    _time.GetUtcNow() - last.At < PollInterval)
                    return;

                var response = await readEntries(token).ConfigureAwait(false);
                if (!Current() || response.ValueKind != JsonValueKind.Object ||
                    !response.TryGetProperty("entries", out var rows) || rows.ValueKind != JsonValueKind.Array) return;
                var entries = rows.EnumerateArray().Select(ParseEntry).ToArray();
                var previous = ReadFile(path);
                var lastSeen = previous?.LastSeenEntryId ?? 0;
                var maximum = entries.Select(row => row.EntryId).DefaultIfEmpty(0).Max();
                var positive = previous is null ? [] : entries
                    .Where(row => row.EntryId > lastSeen && row.Delta > 0)
                    .OrderByDescending(row => row.EntryId).DistinctBy(row => row.EntryId).ToArray();
                var notices = Retain(positive.Where(row => IsSpecial(row.Kind)).Concat(previous?.Entries ?? []));
                var newNotice = notices.Any(row => row.EntryId > lastSeen);
                if (previous is null || maximum > lastSeen || !notices.SequenceEqual(previous.Entries))
                {
                    if (!WriteFile(path, new(Math.Max(lastSeen, maximum), notices), Current)) return;
                }
                if (!Current()) return;
                lane.LastRefresh = (generation, _time.GetUtcNow());
                if (positive.Length != 0) publish(positive[0].BalanceAfter, newNotice);
            }
            finally { lane.Gate.Release(); }
        }
        catch (Exception error) when (error is AccountBridgeHostException or HttpRequestException or
            IOException or UnauthorizedAccessException or JsonException or TimeoutException or OperationCanceledException)
        {
            // Leave the cursor intact on a failed read so a later trigger can retry.
        }
    }

    private static bool IsSpecial(string kind) => kind is "gift" or "grant" or "compensation" or "welfare" or "manual";

    private PointsCreditEntry[] Retain(IEnumerable<PointsCreditEntry> entries) =>
        entries.Where(row => row.CreatedAt >= _time.GetUtcNow().AddDays(-30))
            .DistinctBy(row => row.EntryId).OrderByDescending(row => row.EntryId).Take(Limit).ToArray();

    private static PointsCreditEntry ParseEntry(JsonElement row)
    {
        if (row.ValueKind != JsonValueKind.Object ||
            !Integer("entryId", out var id) || id <= 0 ||
            !Integer("delta", out var delta) ||
            !Integer("balanceAfter", out var balance) || balance < 0 ||
            !String("kind", out var kind) || string.IsNullOrWhiteSpace(kind) ||
            !String("sourceKey", out var sourceKey) ||
            !row.TryGetProperty("createdAtUtc", out var time) || time.ValueKind != JsonValueKind.String ||
            !time.TryGetDateTimeOffset(out var createdAt) || createdAt == default)
            throw new JsonException("Invalid points credit ledger entry.");
        return new(id, kind, sourceKey, delta, balance, createdAt);

        bool Integer(string name, out long value)
        {
            value = 0;
            return row.TryGetProperty(name, out var field) && field.ValueKind == JsonValueKind.Number &&
                field.TryGetInt64(out value);
        }

        bool String(string name, out string value)
        {
            value = "";
            if (!row.TryGetProperty(name, out var field) || field.ValueKind != JsonValueKind.String) return false;
            value = field.GetString()!;
            return true;
        }
    }

    private static Snapshot? ReadFile(string path)
    {
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            var snapshot = JsonSerializer.Deserialize<Snapshot>(stream, Json);
            return snapshot is { LastSeenEntryId: >= 0, Entries.Length: <= Limit } &&
                snapshot.Entries.All(row => row is { EntryId: > 0, Delta: > 0, BalanceAfter: >= 0, SourceKey: not null } &&
                    row.EntryId <= snapshot.LastSeenEntryId && IsSpecial(row.Kind) && row.CreatedAt != default)
                ? snapshot : null;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException or JsonException)
        { return null; }
    }

    private static bool WriteFile(string path, Snapshot snapshot, Func<bool> current)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                JsonSerializer.Serialize(stream, snapshot, Json);
                stream.Flush(flushToDisk: true);
            }
            if (!current()) return false;
            if (File.Exists(path)) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
            return true;
        }
        finally { File.Delete(temporary); }
    }
}
