using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using StarBridge.Core.Ships;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

internal sealed record HangarLogMarker(string PledgeKey, string Action, DateOnly OccurredOn,
    string? FromTitle = null, string? ToTitle = null);
internal sealed record HangarLogEntry(string PledgeKey, string Action, DateOnly OccurredOn,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] int Page,
    string? FromTitle = null, string? ToTitle = null, int? Seq = null)
{
    internal HangarLogMarker Marker => new(PledgeKey, Action, OccurredOn, FromTitle, ToTitle);
    internal HangarLogMarker Key => Marker;

    internal HangarLogEntry NormalizeTitles(Func<string, ShipPresentation> lookup)
    {
        if (Action != "upgraded") return this with { FromTitle = null, ToTitle = null };
        var from = CatalogName(FromTitle);
        var to = CatalogName(ToTitle);
        return from is not null && to is not null
            ? this with { FromTitle = from, ToTitle = to }
            : this with { Action = "unknown", Page = 0, FromTitle = null, ToTitle = null };

        string? CatalogName(string? title) =>
            HangarLogBatch.SafeTitle(title) && lookup(title!) is { CatalogId: not null } ship
                ? ship.EnglishName : null;
    }
}

internal sealed record HangarLogObservation(HangarLogEntry Entry, string? ItemTitle, string Category, int Position = 0);
internal sealed record HangarLogBatch(string Status, int PagesRead, int? PageCount, DateOnly? OldestOn,
    IReadOnlyList<HangarLogObservation> Entries)
{
    internal static readonly HangarLogBatch Incomplete = new("incomplete", 0, null, null, []);
    private static readonly Regex PrivateTitle = new(@"[@$]|\b(?:order|value|receipt)\b|[0-9]{8,}|\b[0-9]{1,2}:[0-9]{2}\b",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    internal static bool SafeTitle(string? value) => value is { Length: > 0 and <= 256 } &&
        !string.IsNullOrWhiteSpace(value) && !value.EnumerateRunes().Any(r =>
            System.Text.Rune.GetUnicodeCategory(r) is UnicodeCategory.Control or UnicodeCategory.Format ||
            r.Value == 0xfffd) && !PrivateTitle.IsMatch(value);

    internal static HangarLogBatch Parse(JsonElement json, int startPage, string ownerHandle)
    {
        try
        {
            AllowFields(json, "status", "pagesRead", "pageCount", "oldestOn", "entries", "unrecognized");
            if (json.TryGetProperty("unrecognized", out var unrecognized) && unrecognized.GetInt32() is < 0 or > 500)
                return Incomplete;
            var status = json.GetProperty("status").GetString();
            var pages = json.GetProperty("pagesRead").GetInt32();
            var count = json.TryGetProperty("pageCount", out var total) ? total.GetInt32() : (int?)null;
            var reportedOldest = json.TryGetProperty("oldestOn", out var min) ? Date(min) : (DateOnly?)null;
            var rows = json.GetProperty("entries");
            if (status is not ("complete" or "incomplete" or "unsupported") || pages is < 0 or > 20 ||
                count is < 0 or > 10000 || count is null && (pages > 0 || status == "complete") ||
                status != "complete" && startPage + pages > 10000 ||
                pages > 0 && startPage + pages - 1 > count || rows.GetArrayLength() > 10000)
                return Incomplete;
            var entries = new List<HangarLogObservation>();
            var positions = new HashSet<(int Page, int Position)>();
            var lastPage = startPage;
            DateOnly? oldest = null;
            bool TitleAllowed(string? value) => SafeTitle(value) &&
                (string.IsNullOrWhiteSpace(ownerHandle) ||
                 !value!.Contains(ownerHandle, StringComparison.OrdinalIgnoreCase));
            foreach (var row in rows.EnumerateArray())
            {
                AllowFields(row, "pledgeKey", "action", "occurredOn", "page", "position", "fromTitle", "toTitle", "itemTitle", "category");
                var key = row.GetProperty("pledgeKey").GetString();
                var action = row.GetProperty("action").GetString();
                var date = Date(row.GetProperty("occurredOn"));
                var page = row.GetProperty("page").GetInt32();
                var position = row.GetProperty("position").GetInt32();
                var from = ReadString(row, "fromTitle", allowNull: action == "upgraded");
                var to = ReadString(row, "toTitle", allowNull: action == "upgraded");
                var item = ReadString(row, "itemTitle");
                var category = row.GetProperty("category").GetString();
                if (key is not { Length: 8 or 9 } || !key.All(char.IsAsciiDigit) ||
                    action is not ("created" or "upgraded" or "reclaimed" or "giftClaimed" or "gifted" or "unknown") ||
                    category is not ("ship" or "package" or "other" or "none") ||
                    position is < 0 or >= 500 || !positions.Add((page, position)) ||
                    count is null || page < lastPage || page > count ||
                    page >= startPage + pages + (status == "complete" || pages == 20 ? 0 : 1))
                    return Incomplete;
                lastPage = page;
                if (oldest is null || date < oldest) oldest = date;
                if (action != "upgraded" && (from is not null || to is not null))
                    return Incomplete;
                if (item is not null && (action is not ("reclaimed" or "gifted") ||
                    category is not ("ship" or "package") || !TitleAllowed(item)))
                    return Incomplete;
                entries.Add(new(new(key, action, date, page, from, to), item, category, position));
            }
            return oldest == reportedOldest ? new(status, pages, count, oldest, entries) : Incomplete;
        }
        catch (Exception error) when (error is InvalidOperationException or FormatException or KeyNotFoundException or JsonException)
        {
            return Incomplete;
        }
    }

    private static DateOnly Date(JsonElement value) =>
        DateOnly.TryParseExact(value.GetString(), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) &&
        date.Year >= 2011 ? date : throw new FormatException("Invalid calendar date.");

    private static string? ReadString(JsonElement value, string name, bool allowNull = false)
    {
        if (!value.TryGetProperty(name, out var field)) return null;
        return field.GetString() ?? (allowNull ? null : throw new FormatException());
    }

    private static void AllowFields(JsonElement value, params string[] names)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var property in value.EnumerateObject())
            if (!names.Contains(property.Name) || !seen.Add(property.Name)) throw new JsonException();
    }
}

internal sealed record HangarLogCursor(int NextPage = 1, HangarLogMarker? Newest = null);
internal sealed record HangarLogStatus(string Status = "none", int PagesRead = 0, DateOnly? OldestOn = null);
internal sealed record HangarLogFormer(string Id, HangarLogEntry Entry, string CatalogTitle);
internal sealed record HangarLogData(HangarLogCursor Cursor, HangarLogStatus Reading,
    HangarLogEntry[] Entries, HangarLogFormer[] Supplements)
{
    internal static readonly HangarLogData Empty = new(new(), new(), [], []);
}

// Sidecars in the same owner-hashed namespace as the local inventory. Write the
// journal before its cursor under the inventory lock. An interrupted cursor
// write can repeat pages safely; it cannot skip uncommitted entries.
public sealed partial class LocalHangarStore
{
    private static readonly JsonSerializerOptions LogJson = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
        MaxDepth = 16
    };
    private readonly Func<string, ShipPresentation> _lookupUpgradeShip = HangarShipNames.Lookup;

    internal LocalHangarStore(string root, Func<string, ShipPresentation> lookupUpgradeShip) : this(root) =>
        _lookupUpgradeShip = lookupUpgradeShip;

    private sealed record LogEnvelope<T>(int SchemaVersion, string OwnerHash, T Data, string Integrity);
    private sealed record LogJournal(HangarLogStatus Reading, HangarLogEntry[] Entries, HangarLogFormer[] Supplements);
    private string LogPath(BridgeAccountContext owner) => Path.Combine(_directory, OwnerHash(owner) + ".hangar-log-v1.json");
    private string CursorPath(BridgeAccountContext owner) => Path.Combine(_directory, OwnerHash(owner) + ".hangar-log-resume-v1.json");
    private static string LogIntegrity<T>(string ownerHash, T data) =>
        Hash(JsonSerializer.SerializeToUtf8Bytes(new { ownerHash, data }, LogJson));

    private T? ReadLogFile<T>(string ownerHash, string path) where T : class
    {
        if (!CheckDirectory() || !CheckFile(path)) return null;
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
        if (stream.Length is <= 0 or > MaximumBytes) throw new InvalidDataException("Invalid hangar log size.");
        using var document = JsonDocument.Parse(stream, new JsonDocumentOptions { MaxDepth = 16 });
        RejectDuplicateProperties(document.RootElement);
        var envelope = document.RootElement.Deserialize<LogEnvelope<T>>(LogJson);
        if (envelope is null || envelope.SchemaVersion != 1 || envelope.OwnerHash != ownerHash ||
            envelope.Data is null || envelope.Integrity != LogIntegrity(ownerHash, envelope.Data))
            throw new InvalidDataException("Invalid hangar log ownership or integrity.");
        return envelope.Data;
    }

    private HangarLogData ReadLogCore(BridgeAccountContext storage)
    {
        var hash = OwnerHash(storage);
        var journal = ReadLogFile<LogJournal>(hash, LogPath(storage));
        if (journal is null) return HangarLogData.Empty;
        if (journal is not { Reading: not null, Entries: not null, Supplements: not null })
            throw new InvalidDataException("Invalid hangar journal.");
        // A missing seq remains null during integrity verification for legacy journals.
        var entries = journal.Entries.Select(e => e.NormalizeTitles(_lookupUpgradeShip))
            .DistinctBy(e => (e.Marker, e.Seq))
            .Select((e, index) => e with { Seq = e.Seq ?? index }).ToArray();
        var supplements = journal.Supplements.Select((s, index) => s with
            { Entry = s.Entry.NormalizeTitles(_lookupUpgradeShip) with { Seq = s.Entry.Seq ?? entries.Length + index } })
            .Where(s => s.Entry.Action != "unknown").DistinctBy(s => s.Entry.Marker).ToArray();
        HangarLogCursor? cursor;
        try { cursor = ReadLogFile<HangarLogCursor>(hash, CursorPath(storage)); }
        catch (Exception error) when (IsStorageError(error)) { cursor = null; }
        if (cursor is not { NextPage: >= 1 and <= 10000 }) cursor = new();
        if (cursor.Newest is { } marker)
        {
            var normalized = new HangarLogEntry(marker.PledgeKey, marker.Action, marker.OccurredOn, 0,
                marker.FromTitle, marker.ToTitle).NormalizeTitles(_lookupUpgradeShip).Marker;
            if (normalized.Action == "unknown") cursor = cursor with { Newest = null };
            else if (entries.Any(e => e.Marker == normalized) || supplements.Any(s => s.Entry.Marker == normalized))
                cursor = cursor with { Newest = normalized };
            else cursor = new();
        }
        return new(cursor, journal.Reading, entries, supplements);
    }

    private void CommitLogFile<T>(string path, string ownerHash, T data, Func<bool> canCommit)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new LogEnvelope<T>(1, ownerHash, data, LogIntegrity(ownerHash, data)), LogJson);
        if (bytes.Length > MaximumBytes) throw new InvalidDataException("The hangar log exceeds the local storage limit.");
        Commit(path, bytes, CheckFile(path), canCommit);
    }

    internal HangarLogData ReadLog(BridgeAccountContext owner)
    {
        try
        {
            var storage = StorageOwner(owner);
            var data = ReadLogCore(storage);
            CheckCanCommit(() => StorageOwner(owner) == storage);
            return data;
        }
        catch (Exception error) when (IsStorageError(error) || error is LocalHangarStoreException)
        { return HangarLogData.Empty; }
    }

    internal HangarLogData SaveLog(BridgeAccountContext owner, LocalHangarSnapshot snapshot, HangarLogCursor plan,
        HangarLogBatch batch, Func<bool> canCommit)
    {
        try
        {
            var storage = StorageOwner(owner);
            CheckDirectory();
            CheckFile(GetPath(storage) + ".lock");
            using var writeLock = new FileStream(GetPath(storage) + ".lock", FileMode.Open, FileAccess.ReadWrite, FileShare.None);
            var data = ReadLogCore(storage);
            var current = ReadCore(storage);
            if (data.Cursor != plan || current.Revision != snapshot.Revision || current.OperationId != snapshot.OperationId)
                return data with { Reading = new("incomplete", batch.PagesRead, batch.OldestOn) };
            var next = HangarLogMerge.Incorporate(data, snapshot, batch, _lookupUpgradeShip);
            var hash = OwnerHash(storage);
            bool Current() => canCommit() && StorageOwner(owner) == storage;
            CommitLogFile(LogPath(storage), hash, new LogJournal(next.Reading, next.Entries, next.Supplements), Current);
            CommitLogFile(CursorPath(storage), hash, next.Cursor, Current);
            return next;
        }
        catch (Exception error) when (IsStorageError(error) || error is LocalHangarStoreException)
        { return ReadLog(owner) with { Reading = new("incomplete", batch.PagesRead, batch.OldestOn) }; }
    }
}
