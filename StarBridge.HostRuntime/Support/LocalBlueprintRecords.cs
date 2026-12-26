using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Support;

internal sealed record BlueprintRow(string Key, string Name, DateTimeOffset FirstReceivedAt,
    DateTimeOffset LastReceivedAt, int Count, string Source, string? MissionId, string? Definition, string? ObjectiveId, string? NameEn = null);
internal sealed record BlueprintSnapshot(BlueprintRow[] Records, bool Imported, HashSet<string> Seen,
    BlueprintTranslation[]? Translations = null, BlueprintFingerprintLink[]? Links = null)
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public int DiscardedReceipts { get; init; }
    [JsonIgnore]
    internal int DroppedRows { get; init; }
    internal static BlueprintSnapshot Empty => new([], false, []);
}

internal sealed class LocalBlueprintRecords(string dataRoot) : IAsyncDisposable
{
    internal const string FileName = "records.json";
    private const long MaximumBytes = 16 * 1024 * 1024;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow
    };
    private readonly string _root = Path.GetFullPath(dataRoot);
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly object _sync = new();
    private Task _writer = Task.CompletedTask;
    private bool _stopping;
    internal int WriteFailures { get; private set; }

    internal string DirectoryFor(BridgeAccountContext owner)
    {
        if (!owner.IsComplete || new[] { owner.Environment, owner.Authority, owner.Subject }
            .Any(s => s.Length > 2048 || s.Any(char.IsControl))) throw new InvalidDataException();
        var hash = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
            new[] { owner.Environment, owner.Authority, owner.Subject })));
        return Path.Combine(_root, "blueprint-records-v1", hash);
    }

    internal void Observe(BridgeAccountContext owner, BlueprintReceipt[] batch, Func<bool> current)
    {
        lock (_sync)
        {
            if (_stopping || batch.Length == 0) return;
            var before = _writer;
            _writer = Task.Run(async () =>
            {
                await before.ConfigureAwait(false);
                try { await MergeAsync(owner, batch, current, default, import: false).ConfigureAwait(false); }
                catch (OperationCanceledException) { }
                catch (Exception) { WriteFailures++; }
            });
        }
    }

    internal Task FlushAsync() { lock (_sync) return _writer; }
    public async ValueTask DisposeAsync()
    {
        lock (_sync) _stopping = true;
        await FlushAsync().ConfigureAwait(false);
    }

    internal async Task<BlueprintSnapshot> ReadAsync(BridgeAccountContext owner, CancellationToken token = default)
    {
        await FlushAsync().WaitAsync(token).ConfigureAwait(false);
        return await WithLease(owner, path => Project(Read(path, out _)), token).ConfigureAwait(false);
    }

    private async Task<T> WithLease<T>(BridgeAccountContext owner, Func<string, T> action, CancellationToken token)
    {
        await _gate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            token.ThrowIfCancellationRequested();
            var directory = DirectoryFor(owner);
            var path = Path.Combine(directory, FileName);
            LocalMissionRecordsStore.CheckFiles(path);
            Directory.CreateDirectory(directory);
            LocalMissionRecordsStore.CheckFiles(path);
            using var lease = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite,
                FileShare.None, 1, FileOptions.DeleteOnClose);
            return action(path);
        }
        finally { _gate.Release(); }
    }

    internal Task<(int Added, int AlreadyKnown)> MergeAsync(BridgeAccountContext owner, BlueprintReceipt[] incoming,
        Func<bool> current, CancellationToken token = default, bool import = true)
    {
        void Guard()
        {
            if (token.IsCancellationRequested || !current()) throw new OperationCanceledException();
        }
        Guard();
        return WithLease(owner, path =>
        {
            Guard();
            var disk = Read(path, out var validPrimary);
            // Persist unpromoted aggregates. A later batch can make a previously unique alias ambiguous.
            var rows = disk.Records.ToDictionary(r => r.Key, StringComparer.Ordinal);
            var translations = new HashSet<BlueprintTranslation>(disk.Translations ?? []);
            var batch = new List<BlueprintReceipt>();
            foreach (var receipt in incoming)
            {
                token.ThrowIfCancellationRequested();
                if (BlueprintReceipt.CleanName(receipt.Name) is not { } name) continue;
                var english = BlueprintReceipt.CleanName(receipt.NameEn);
                batch.Add(receipt with { Name = name, NameEn = english });
                if (english != null) translations.Add(new(BlueprintReceipt.Normalize(name), BlueprintReceipt.Normalize(english)));
            }
            var unique = UniqueKeys(translations);
            var displays = unique.ToLookup(pair => pair.Value, pair => pair.Key);
            var links = ActiveLinks(disk, unique);
            var seen = disk.Seen;
            var fresh = new HashSet<string>();
            var changed = translations.Count != (disk.Translations?.Length ?? 0);
            foreach (var receipt in batch)
            {
                token.ThrowIfCancellationRequested();
                var key = BlueprintReceipt.Normalize(receipt.NameEn ?? receipt.Name);
                rows.TryGetValue(key, out var row);
                if (receipt.NameEn != null && row is { NameEn: null })
                {
                    row = row with { Name = receipt.Name, NameEn = receipt.NameEn };
                    rows[key] = row;
                    changed = true;
                }
                var fingerprint = receipt.Fingerprint(key);
                if (!seen.Add(fingerprint)) continue;
                fresh.Add(fingerprint);
                if (row is null)
                {
                    rows[key] = new(key, receipt.Name, receipt.At, receipt.At, 1, import ? "import" : "live",
                        receipt.MissionId, receipt.Definition, receipt.ObjectiveId, receipt.NameEn);
                    continue;
                }
                rows[key] = row with
                {
                    FirstReceivedAt = receipt.At < row.FirstReceivedAt ? receipt.At : row.FirstReceivedAt,
                    LastReceivedAt = receipt.At > row.LastReceivedAt ? receipt.At : row.LastReceivedAt,
                    Count = row.Count + 1,
                    MissionId = row.MissionId ?? receipt.MissionId,
                    Definition = row.Definition ?? receipt.Definition,
                    ObjectiveId = row.ObjectiveId ?? receipt.ObjectiveId
                };
            }

            // Only replay can establish a correspondence between two opaque legacy hashes.
            foreach (var receipt in batch)
            {
                token.ThrowIfCancellationRequested();
                var raw = BlueprintReceipt.Normalize(receipt.NameEn ?? receipt.Name);
                var key = receipt.NameEn is null ? unique.GetValueOrDefault(raw, raw) : raw;
                foreach (var display in displays[key])
                {
                    if (display == key || !rows.TryGetValue(display, out var old) || old.NameEn != null) continue;
                    var original = receipt.Fingerprint(display);
                    if (seen.Contains(original) && links.Add(new(display, key, original, receipt.Fingerprint(key))))
                        changed = true;
                }
            }
            var converted = links.ToDictionary(l => l.Original, l => l.Target);
            string Resolve(string hash) => converted.GetValueOrDefault(hash, hash);
            var known = seen.Where(hash => !fresh.Contains(hash)).Select(Resolve).ToHashSet();
            var added = fresh.Count(hash => known.Add(Resolve(hash)));
            if (changed || fresh.Count != 0 || import && !disk.Imported || !validPrimary)
            {
                var next = new BlueprintSnapshot(rows.Values.ToArray(), disk.Imported || import, seen,
                    translations.ToArray(), links.ToArray()) { DiscardedReceipts = disk.DiscardedReceipts };
                LocalMissionRecordsStore.CheckFiles(path);
                var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                try
                {
                    Guard();
                    using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write,
                        FileShare.None, 4096, FileOptions.WriteThrough))
                    {
                        JsonSerializer.Serialize(stream, next, Json);
                        if (stream.Length > MaximumBytes) throw new IOException("Blueprint records size limit.");
                        stream.Flush(true);
                    }
                    Guard();
                    if (validPrimary) File.Replace(temp, path, path + ".bak");
                    else File.Move(temp, path);
                }
                finally
                {
                    try { File.Delete(temp); }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
            }
            return (added, incoming.Length - added);
        }, token);
    }

    private static Dictionary<string, string> UniqueKeys(IEnumerable<BlueprintTranslation> translations) =>
        translations.GroupBy(t => t.Display, StringComparer.Ordinal).Where(g => g.Count() == 1)
            .ToDictionary(g => g.Key, g => g.Single().Key, StringComparer.Ordinal);

    private static HashSet<BlueprintFingerprintLink> ActiveLinks(BlueprintSnapshot disk, Dictionary<string, string> unique) =>
        (disk.Links ?? []).Where(l => unique.GetValueOrDefault(l.Display) == l.Key).ToHashSet();

    // Promotion is a read projection. Never feed projected rows back into a subsequent merge.
    private static BlueprintSnapshot Project(BlueprintSnapshot disk)
    {
        var rows = disk.Records.ToDictionary(r => r.Key, StringComparer.Ordinal);
        var unique = UniqueKeys(disk.Translations ?? []);
        // Raw rows retain insertion order, even though the public page sorts by last receipt.
        var firstSources = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var row in disk.Records)
        {
            var target = row.NameEn == null ? unique.GetValueOrDefault(row.Key, row.Key) : row.Key;
            firstSources.TryAdd(target, row.Source);
        }
        foreach (var (display, key) in unique.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            if (display == key || !rows.TryGetValue(display, out var old) || old.NameEn != null) continue;
            rows.Remove(display);
            var named = rows[key];
            rows[key] = named with
            {
                FirstReceivedAt = old.FirstReceivedAt < named.FirstReceivedAt ? old.FirstReceivedAt : named.FirstReceivedAt,
                LastReceivedAt = old.LastReceivedAt > named.LastReceivedAt ? old.LastReceivedAt : named.LastReceivedAt,
                Count = old.Count + named.Count,
                Source = firstSources[key],
                MissionId = named.MissionId ?? old.MissionId,
                Definition = named.Definition ?? old.Definition,
                ObjectiveId = named.ObjectiveId ?? old.ObjectiveId
            };
        }
        var seen = new HashSet<string>(disk.Seen);
        foreach (var link in ActiveLinks(disk, unique))
        {
            if (!seen.Remove(link.Original) || seen.Add(link.Target)) continue;
            var row = rows[link.Key];
            if (row.Count <= 1) throw new JsonException();
            rows[link.Key] = row with { Count = row.Count - 1 };
        }
        return disk with
        {
            Records = rows.Values.OrderByDescending(r => r.LastReceivedAt).ThenBy(r => r.Key, StringComparer.Ordinal).ToArray(),
            Seen = seen, Translations = null, Links = null
        };
    }

    private static BlueprintRow? CleanRow(BlueprintRow? row)
    {
        if (row is null || BlueprintReceipt.CleanName(row.Name) is not { } name) return null;
        var english = BlueprintReceipt.CleanName(row.NameEn);
        if (row.Key != BlueprintReceipt.Normalize(english ?? name)) return null;
        return row with { Name = name, NameEn = english };
    }

    private static BlueprintSnapshot Read(string path, out bool validPrimary)
    {
        var snapshot = TryRead(path);
        validPrimary = snapshot is not null;
        return snapshot ?? TryRead(path + ".bak") ?? BlueprintSnapshot.Empty;
    }

    private static BlueprintSnapshot? TryRead(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            if (stream.Length > MaximumBytes) throw new JsonException();
            var data = JsonSerializer.Deserialize<BlueprintSnapshot>(stream, Json);
            if (data?.Records is null || data.Seen is null ||
                data.Seen.Any(s => s is not { Length: 64 } || !s.All(char.IsAsciiHexDigitUpper)) ||
                data.DiscardedReceipts < 0) throw new JsonException();
            var rows = data.Records.Select(CleanRow).OfType<BlueprintRow>().ToArray();
            var dropped = data.Records.Length - rows.Length;
            var discarded = data.Seen.Count - rows.Sum(r => (long)r.Count);
            if (rows.Any(r => r.Count < 1 ||
                    r.Source is not ("live" or "import") || r.FirstReceivedAt == default ||
                    r.LastReceivedAt < r.FirstReceivedAt ||
                    new[] { r.MissionId, r.Definition, r.ObjectiveId }.Any(id => id != null && BlueprintReceipt.Identifier(id) != id)) ||
                rows.Select(r => r.Key).Distinct().Count() != rows.Length ||
                discarded < data.DiscardedReceipts || dropped == 0 && discarded != data.DiscardedReceipts)
                throw new JsonException();
            var translations = rows.Where(r => r.NameEn != null)
                .Select(r => new BlueprintTranslation(BlueprintReceipt.Normalize(r.Name), r.Key)).ToHashSet();
            var englishKeys = translations.Select(t => t.Key).ToHashSet();
            foreach (var t in data.Translations ?? [])
                if (t != null && englishKeys.Contains(t.Key) && BlueprintReceipt.CleanName(t.Display) is { } name &&
                    BlueprintReceipt.Normalize(name) == t.Display) translations.Add(t);
            var originals = rows.Where(r => r.NameEn == null).Select(r => r.Key).ToHashSet();
            var links = (data.Links ?? []).Where(l => l != null && originals.Contains(l.Display) &&
                translations.Contains(new(l.Display, l.Key)) && data.Seen.Contains(l.Original) &&
                l.Target is { Length: 64 } && l.Target.All(char.IsAsciiHexDigitUpper)).ToArray();
            if (links.DistinctBy(l => l.Original).Count() != links.Length) throw new JsonException();
            return data with
            {
                Records = rows, Translations = translations.ToArray(), Links = links,
                DroppedRows = dropped, DiscardedReceipts = (int)discarded
            };
        }
        catch (FileNotFoundException) { return null; }
        catch (JsonException)
        {
            File.Move(path, path + "." + Guid.NewGuid().ToString("N") + ".corrupt");
            return null;
        }
    }
}

internal sealed record BlueprintTranslation(string Display, string Key);
internal sealed record BlueprintFingerprintLink(string Display, string Key, string Original, string Target);
