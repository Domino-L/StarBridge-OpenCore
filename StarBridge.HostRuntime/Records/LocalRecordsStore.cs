using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed record RecordDay(DateOnly Date, Dictionary<string, long> Counts, int SchemaVersion = 1);
internal sealed record ModelChange(string Model, DateOnly Date);
internal sealed record HangarRecord(DateOnly Date, int Ships, int Models, decimal? ValueEstimate,
    string Basis, string[] Added, string[] Removed, int SchemaVersion = 1);
internal sealed record OrganizationRecord(DateOnly Date, string Organization, string Change, int SchemaVersion = 1);
internal sealed record EarnedRecord(DateOnly? Date, string Achievement, string Source, int SchemaVersion = 1);
internal sealed record RecordReceipt(DateOnly Date, string Digest, int SchemaVersion = 1, string? CoverageDigest = null);

internal sealed class RecordsSnapshot
{
    public int SchemaVersion { get; set; } = 1;
    public string Choice { get; set; } = "defaultOn";
    public bool NoticeShown { get; set; }
    public DateOnly? RecordingSince { get; set; }
    public DateOnly? FirstLiveDay { get; set; }
    public DateOnly? BackfilledBefore { get; set; }
    public DateOnly? LastImport { get; set; }
    public DateOnly[]? LegacyHistoryDays { get; set; }
    public List<RecordDay> Days { get; set; } = [];
    public List<RecordReceipt> Receipts { get; set; } = [];
    public List<HangarRecord> Hangar { get; set; } = [];
    public string[]? Organizations { get; set; }
    public List<OrganizationRecord> OrganizationHistory { get; set; } = [];
    public List<EarnedRecord> Achievements { get; set; } = [];

    internal bool ChoiceConfirmed { get; set; } = true;
    internal bool SetupChoiceUnconfirmed { get; set; }
    internal string? OnboardingOperationId { get; set; }
    internal bool InheritedSetupChoice { get; set; }
    internal bool CanInheritSetupChoice { get; set; }
    internal bool ReadOnly { get; set; }
    internal bool DetailsUnavailable { get; set; }
    // The primary's first line is not JSON at all (zero bytes, zeros, foreign bytes):
    // no version can be read from it and nothing in it is recoverable.
    internal bool Unidentifiable { get; set; }
    internal bool Enabled => ChoiceConfirmed && Choice != "off";

    internal void Upgrade()
    {
        if (SchemaVersion is < 0 or > 1)
            throw new InvalidDataException();
        SchemaVersion = 1;
        Days = Days.Select(row => row with { Counts = row.Counts ?? new(), SchemaVersion = Version(row.SchemaVersion) }).ToList();
        Receipts = Receipts.Select(row => row with { SchemaVersion = Version(row.SchemaVersion) }).ToList();
        Hangar = Hangar.Select(row => row with { SchemaVersion = Version(row.SchemaVersion),
            Added = ReadOnly ? row.Added ?? [] : row.Added,
            Removed = ReadOnly ? row.Removed ?? [] : row.Removed,
            ValueEstimate = row.Basis == "inferred" ? null : row.ValueEstimate }).ToList();
        OrganizationHistory = OrganizationHistory.Select(row => row with { SchemaVersion = Version(row.SchemaVersion) }).ToList();
        Achievements = Achievements.Select(row => row with { SchemaVersion = Version(row.SchemaVersion) }).ToList();
    }

    private static int Version(int version) => version is 0 or 1 ? 1 : throw new InvalidDataException();

    internal void Trim(DateOnly now)
    {
        var oldest = now.AddYears(-2);
        if (now <= new DateOnly(2027, 12, 31) && oldest > new DateOnly(2026, 12, 1))
            oldest = new(2026, 12, 1);
        Trim(Days, 3660, row => row.Date, oldest);
        Trim(Hangar, 1000, row => row.Date, oldest);
        Trim(OrganizationHistory, 500, row => row.Date, oldest);
        Trim(Achievements, 2000, row => row.Date ?? now, oldest);
    }

    internal static void Trim<T>(List<T> rows, int limit, Func<T, DateOnly> date, DateOnly oldest)
    {
        foreach (var row in rows.Where(row => date(row) < oldest).OrderBy(date).Take(Math.Max(0, rows.Count - limit)).ToArray())
            rows.Remove(row);
    }
}

internal sealed class LocalRecordsStore : IDisposable
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private sealed record RecordLine(string Type, int SchemaVersion, JsonElement Data);
    private sealed record Header(string? Choice, bool NoticeShown, DateOnly? RecordingSince,
        DateOnly? FirstLiveDay, DateOnly? BackfilledBefore, DateOnly? LastImport, string[]? Organizations, DateOnly[]? LegacyHistoryDays = null);
    private readonly string _path;
    private readonly FirstUseLocalRecordsChoiceStore _setup;
    private string ChoicePath => _path + ".choice";
    private string ChoiceRequiredPath => ChoicePath + ".required";
    private string RoomCheckpointPath => _path + ".room";
    private string GameplayPath => Path.Combine(Path.GetDirectoryName(_path)!, "gameplay.jsonl");
    private string LegsPath => Path.Combine(Path.GetDirectoryName(_path)!, "legs.jsonl");
    private string ShipsPath => Path.Combine(Path.GetDirectoryName(_path)!, "ships.json");
    private sealed record ChoiceFile(int SchemaVersion, string Choice, bool NoticeShown, DateOnly? RecordingSince,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingDefault)]
        JsonElement Source = default,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingDefault)]
        JsonElement OperationId = default)
    {
        internal string? SourceName => Source.ValueKind == JsonValueKind.String ? Source.GetString() : null;
        internal bool HasValidProvenance => (Source.ValueKind, SourceName, OperationId.ValueKind) switch
        {
            (JsonValueKind.Undefined, _, JsonValueKind.Undefined) => true,
            (JsonValueKind.String, "setup", JsonValueKind.Undefined) => true,
            (JsonValueKind.String, "onboarding", JsonValueKind.String) => LocalFirstUseValidation.Id(OperationId.GetString()),
            _ => false
        };
    }
    private FileStream? _lease;

    internal LocalRecordsStore(string root, BridgeAccountContext owner)
    {
        if (!owner.IsComplete || new[] { owner.Environment, owner.Authority, owner.Subject }
            .Any(s => s.Length > 2048 || s.Any(char.IsControl))) throw new InvalidDataException();
        OwnerHash = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
            new[] { owner.Environment, owner.Authority, owner.Subject })));
        _setup = new(root);
        _path = Path.Combine(Path.GetFullPath(root), "gameplay-records-v1", OwnerHash, "records.jsonl");
        CheckPaths();
    }

    internal string OwnerHash { get; }

    internal string Digest(string purpose, string id) => Convert.ToHexString(SHA256.HashData(
        Encoding.UTF8.GetBytes(OwnerHash + "\n" + purpose + "\n" + id)).AsSpan(0, 16));

    internal void Acquire()
    {
        if (_lease is not null) return;
        CheckPaths();
        Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
        CheckPaths();
        _lease = new FileStream(_path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    internal RecordsSnapshot Read()
    {
        CheckPaths();
        var main = TryRead(_path);
        var unidentifiable = main is { Unidentifiable: true };
        if (unidentifiable)
        {
            // Keep the unreadable primary aside and continue from the backup. Only under the
            // writer lease; an unleased read just ignores it until the lease is taken.
            if (_lease is not null) Quarantine();
            main = null;
        }
        var backup = main is null ? TryRead(_path + ".bak") : null;
        if (backup is { Unidentifiable: true }) backup = null;
        var details = main ?? backup ?? new();
        var hasDetails = Exists(_path) && !unidentifiable || Exists(_path + ".bak");
        if (main is null && backup is null && hasDetails) details.DetailsUnavailable = true;

        // Only an intact primary W1 header can establish a legacy choice.
        // A backup can supply details, but cannot establish user intent.
        var legacy = main is { ReadOnly: false, Choice: "defaultOn" or "on" or "off" } ? main : null;
        var choice = ReadChoice();
        if (choice is { SchemaVersion: > 1 }) details.ReadOnly = true;
        var choiceAbsent = choice is null && !Exists(ChoicePath) && !Exists(ChoiceRequiredPath);
        var validChoice = choice is { SchemaVersion: 1, Choice: "defaultOn" or "on" or "off", HasValidProvenance: true };
        details.ChoiceConfirmed = validChoice ||
            choiceAbsent && (legacy is not null || !hasDetails);
        if (validChoice && choice is not null)
        {
            (details.Choice, details.NoticeShown) = (choice.Choice, choice.NoticeShown);
            details.InheritedSetupChoice = choice.SourceName == "setup";
            if (choice.SourceName == "onboarding")
            {
                details.OnboardingOperationId = choice.OperationId.GetString();
                RefreshOnboardingChoice(details);
            }
            details.RecordingSince ??= choice.RecordingSince;
        }
        else if (details.ChoiceConfirmed && legacy is not null)
            (details.Choice, details.NoticeShown) = (legacy.Choice, legacy.NoticeShown);
        else
        {
            (details.Choice, details.NoticeShown) = (details.ChoiceConfirmed ? "defaultOn" : "unknown", false);
            details.SetupChoiceUnconfirmed = !details.ReadOnly && choice is { SchemaVersion: 1, HasValidProvenance: false };
        }
        ReadRoomCheckpoint(details);
        details.CanInheritSetupChoice = choiceAbsent && legacy is null && !hasDetails && !details.ReadOnly;
        return details;
    }

    internal void RefreshOnboardingChoice(RecordsSnapshot data)
    {
        var confirmed = false;
        try
        {
            if (data.OnboardingOperationId is { } operationId)
                confirmed = _setup.HasCompletedSetup(operationId);
        }
        catch (Exception error) when (error is LocalFirstUseException or InvalidDataException) { }
        data.ChoiceConfirmed = confirmed;
        data.SetupChoiceUnconfirmed = !confirmed;
    }

    internal RecordsSnapshot ReadForInstalledAccount(bool persistInheritance = true)
    {
        var data = Read();
        if (!data.CanInheritSetupChoice) return data;
        var choice = _setup.Read();
        if (choice == FirstUseLocalRecordsChoice.Missing) return data;
        if (choice == FirstUseLocalRecordsChoice.Unconfirmed)
        {
            (data.Choice, data.ChoiceConfirmed, data.SetupChoiceUnconfirmed) = ("unknown", false, true);
            return data;
        }

        if (!persistInheritance)
        {
            Inherit(data);
            return data;
        }

        // Recheck under the account lease before writing the initial choice.
        // An explicit account choice may have appeared after the first read.
        var release = _lease is null;
        Acquire();
        try
        {
            data = Read();
            if (data.CanInheritSetupChoice)
            {
                Inherit(data);
                WriteChoice(data);
            }
            return data;
        }
        finally
        {
            if (release)
            {
                _lease?.Dispose();
                _lease = null;
            }
        }

        void Inherit(RecordsSnapshot snapshot)
        {
            snapshot.Choice = choice == FirstUseLocalRecordsChoice.On ? "on" : "off";
            snapshot.NoticeShown = true;
            snapshot.InheritedSetupChoice = true;
        }
    }

    private ChoiceFile? ReadChoice()
    {
        try { return JsonSerializer.Deserialize<ChoiceFile>(File.ReadAllText(ChoicePath, new UTF8Encoding(false, true)), Json); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or DecoderFallbackException) { return null; }
    }

    private static bool Exists(string path)
    {
        try { _ = File.GetAttributes(path); return true; }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }

    internal void EnsureChoice(RecordsSnapshot snapshot)
    {
        if (!Exists(ChoicePath)) WriteChoice(snapshot);
    }

    internal void WriteChoice(RecordsSnapshot snapshot)
    {
        if (_lease is null || snapshot.ReadOnly) throw new InvalidOperationException();
        CheckPaths();
        if (ReadChoice() is { SchemaVersion: > 1 }) throw new InvalidOperationException();
        if (!Exists(ChoiceRequiredPath)) AtomicWrite(ChoiceRequiredPath, null, writer => writer.Write("1"));
        AtomicWrite(ChoicePath, null, writer => writer.Write(JsonSerializer.Serialize(
            new ChoiceFile(1, snapshot.Choice, snapshot.NoticeShown, snapshot.RecordingSince,
                snapshot.OnboardingOperationId is not null ? JsonSerializer.SerializeToElement("onboarding")
                    : snapshot.InheritedSetupChoice ? JsonSerializer.SerializeToElement("setup") : default,
                snapshot.OnboardingOperationId is { } operationId ? JsonSerializer.SerializeToElement(operationId) : default), Json)));
    }

    private sealed record RoomCheckpoint(int SchemaVersion, Dictionary<DateOnly, long> Totals);

    private void ReadRoomCheckpoint(RecordsSnapshot data)
    {
        RoomCheckpoint? checkpoint;
        try { checkpoint = JsonSerializer.Deserialize<RoomCheckpoint>(File.ReadAllText(RoomCheckpointPath), Json); }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException or JsonException) { return; }
        if (checkpoint is { SchemaVersion: > 1 }) data.ReadOnly = true;
        if (checkpoint is not { SchemaVersion: 1, Totals: not null }) return;
        foreach (var (date, seconds) in checkpoint.Totals)
        {
            if (seconds <= 0) continue;
            var day = data.Days.Find(row => row.Date == date);
            if (day is null) data.Days.Add(day = new(date, new(StringComparer.Ordinal)));
            day.Counts["roomSecondsEstimate"] = Math.Max(day.Counts.GetValueOrDefault("roomSecondsEstimate"), seconds);
        }
    }

    internal void WriteRoomCheckpoint(RecordsSnapshot data)
    {
        if (_lease is null || data.ReadOnly) throw new InvalidOperationException();
        CheckPaths();
        var totals = data.Days.Where(day => day.Counts.ContainsKey("roomSecondsEstimate"))
            .ToDictionary(day => day.Date, day => day.Counts["roomSecondsEstimate"]);
        AtomicWrite(RoomCheckpointPath, null, writer => writer.Write(JsonSerializer.Serialize(new RoomCheckpoint(1, totals), Json)));
    }

    internal bool HasShips => Exists(ShipsPath) || Exists(ShipsPath + ".bak");

    internal LocalShipRecords ReadShips()
    {
        CheckPaths(ships: true);
        if (TryReadShips(ShipsPath) is { } primary) return primary;
        if (TryReadShips(ShipsPath + ".bak") is { } backup) return backup;
        if (Exists(ShipsPath) || Exists(ShipsPath + ".bak")) throw new InvalidDataException();
        return new();
    }

    private static LocalShipRecords? TryReadShips(string path)
    {
        try
        {
            var records = JsonSerializer.Deserialize<LocalShipRecords>(File.ReadAllText(path, StrictUtf8), Json);
            if (records is { SchemaVersion: > 1 }) throw new InvalidDataException();
            return records is { SchemaVersion: 1, Instances: not null, Others: not null, Assignments: not null, Labels: not null,
                GameplayDays: not null, GameplayReceipts: not null, FirstVisits: not null, Legs: not null } &&
                records.Instances.Count <= LocalShipRecords.InstanceLimit &&
                records.Instances.Values.Concat(records.Others.Values).All(row => row is { Places: not null, DestructionReasons: not null }) &&
                records.GameplayDays.Values.All(row => row is { Counts: not null, Places: not null, Ships: not null } &&
                    row.Places.Values.All(visit => visit is not null) &&
                    (row.ShipBreakdown is null || row.ShipBreakdown.Models is not null &&
                        row.ShipBreakdown.Models.Values.All(ship => ship is not null &&
                            ship.SecondsEstimate >= 0 && ship.OthersSecondsEstimate >= 0 &&
                            ship.OthersSecondsEstimate <= ship.SecondsEstimate && ship.Boardings >= 0 && ship.OwnDestroyed >= 0))) &&
                records.Legs.All(leg => leg is not null) ? records : null;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException or
            JsonException or DecoderFallbackException) { return null; }
    }

    internal void WriteShips(LocalShipRecords records)
    {
        if (_lease is null || records.SchemaVersion != 1) throw new InvalidOperationException();
        CheckPaths(ships: true);
        AtomicWrite(ShipsPath, TryReadShips(ShipsPath) is not null ? ShipsPath + ".bak" : null,
            writer => writer.Write(JsonSerializer.Serialize(records, Json)));
    }
    // The aggregate and its receipts commit together. The two JSONL files
    // can be rebuilt from this snapshot if either projection write fails.
    internal void WriteGameplay(LocalShipRecords records)
    {
        WriteShips(records);
        RepairGameplayProjections(records);
    }

    internal void RepairGameplayProjections(LocalShipRecords records)
    {
        if (_lease is null) throw new InvalidOperationException();
        Repair(GameplayPath, records.GameplayDays.Values);
        Repair(LegsPath, records.Legs);
    }

    private void Repair<T>(string path, IEnumerable<T> rows)
    {
        CheckPaths(projection: path);
        try
        {
            using var actual = File.ReadLines(path, StrictUtf8).GetEnumerator();
            if (rows.All(row => actual.MoveNext() && actual.Current == JsonSerializer.Serialize(row, Json))
                && !actual.MoveNext()) return;
        }
        catch (Exception error) when (error is FileNotFoundException or DecoderFallbackException) { }
        WriteRows(path, rows);
    }

    private static void WriteRows<T>(string path, IEnumerable<T> rows) =>
        AtomicWrite(path, Exists(path) ? path + ".bak" : null, writer =>
        {
            foreach (var row in rows) writer.WriteLine(JsonSerializer.Serialize(row, Json));
        });
    private static RecordsSnapshot? TryRead(string path)
    {
        var snapshot = new RecordsSnapshot();
        var knownVersion = false;
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            // Decode each line independently so malformed bytes in later rows
            // cannot prevent identifying the primary header's schema.
            using var line = new MemoryStream();
            if (!ReadLine(file, line)) return new() { Unidentifiable = true };
            var headerBytes = line.GetBuffer().AsMemory(0, (int)line.Length);
            if (headerBytes.Span.StartsWith(new byte[] { 0xEF, 0xBB, 0xBF })) headerBytes = headerBytes[3..];
            using var document = JsonDocument.Parse(StrictUtf8.GetString(headerBytes.Span));
            var root = document.RootElement;
            if (ReadSchema(root) is not { } schema)
                return new() { ReadOnly = true, DetailsUnavailable = true };
            knownVersion = true;
            snapshot.ReadOnly = schema > 1;
            var header = root.Deserialize<RecordLine>(Json) ?? throw new InvalidDataException();
            var damaged = header.Type != "settings";
            Header settings;
            try { settings = damaged ? new(null, false, null, null, null, null, null) : Parse<Header>(header); }
            catch (Exception error) when (snapshot.ReadOnly && error is JsonException or InvalidDataException)
            { settings = new(null, false, null, null, null, null, null); }
            snapshot.SchemaVersion = 1;
            snapshot.Choice = settings.Choice ?? "unknown";
            snapshot.NoticeShown = settings.NoticeShown;
            snapshot.RecordingSince = settings.RecordingSince;
            snapshot.FirstLiveDay = settings.FirstLiveDay;
            snapshot.BackfilledBefore = settings.BackfilledBefore;
            snapshot.LastImport = settings.LastImport;
            snapshot.LegacyHistoryDays = settings.LegacyHistoryDays;
            snapshot.Organizations = settings.Organizations;
            while (ReadLine(file, line))
            {
                try
                {
                    var row = JsonSerializer.Deserialize<RecordLine>(
                        StrictUtf8.GetString(line.GetBuffer(), 0, (int)line.Length), Json) ?? throw new InvalidDataException();
                    if (row.SchemaVersion > 1) snapshot.ReadOnly = true;
                    if (row.SchemaVersion < 0) throw new InvalidDataException();
                    if (row.SchemaVersion > 1) row = row with { SchemaVersion = 1 };
                    switch (row.Type)
                    {
                        case "day": snapshot.Days.Add(Parse<RecordDay>(row) with { SchemaVersion = row.SchemaVersion }); break;
                        case "receipt": snapshot.Receipts.Add(Parse<RecordReceipt>(row) with { SchemaVersion = row.SchemaVersion }); break;
                        case "hangar": snapshot.Hangar.Add(Parse<HangarRecord>(row) with { SchemaVersion = row.SchemaVersion }); break;
                        case "organization": snapshot.OrganizationHistory.Add(Parse<OrganizationRecord>(row) with { SchemaVersion = row.SchemaVersion }); break;
                        case "achievement": snapshot.Achievements.Add(Parse<EarnedRecord>(row) with { SchemaVersion = row.SchemaVersion }); break;
                        default: damaged = true; break;
                    }
                }
                catch (Exception error) when (error is InvalidDataException or JsonException or DecoderFallbackException)
                { damaged = true; }
            }
            if (damaged && !snapshot.ReadOnly) return null;
            snapshot.Upgrade();
            return snapshot;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return null; }
        catch (Exception error) when (error is InvalidDataException or JsonException or DecoderFallbackException)
        {
            if (knownVersion && !snapshot.ReadOnly) return null;
            // A first line that is not JSON at all cannot carry a newer version.
            if (!knownVersion && error is JsonException or DecoderFallbackException) return new() { Unidentifiable = true };
            snapshot.ReadOnly = true;
            snapshot.DetailsUnavailable = true;
            return snapshot;
        }
    }

    private void Quarantine()
    {
        var stamp = DateTime.UtcNow.ToString("yyyyMMdd'T'HHmmssfff'Z'", System.Globalization.CultureInfo.InvariantCulture);
        var target = _path + ".corrupt-" + stamp;
        for (var n = 1; File.Exists(target); n++) target = _path + ".corrupt-" + stamp + "-" + n;
        File.Move(_path, target);
    }

    private static int? ReadSchema(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) return null;
        int? schema = null;
        foreach (var field in root.EnumerateObject())
        {
            if (!string.Equals(field.Name, "schemaVersion", StringComparison.OrdinalIgnoreCase)) continue;
            if (schema.HasValue || field.Value.ValueKind != JsonValueKind.Number ||
                !field.Value.TryGetInt32(out var version) || version < 0) return null;
            schema = version;
        }
        return schema;
    }

    private static bool ReadLine(FileStream file, MemoryStream line)
    {
        line.SetLength(0);
        for (var value = file.ReadByte(); value >= 0; value = file.ReadByte())
        {
            if (value == '\r')
            {
                var next = file.ReadByte();
                if (next >= 0 && next != '\n') file.Position--;
                return true;
            }
            if (value == '\n') return true;
            line.WriteByte((byte)value);
        }
        return line.Length > 0;
    }

    private static T Parse<T>(RecordLine row) where T : class =>
        row.Data.ValueKind == JsonValueKind.Object && row.Data.Deserialize<T>(Json) is { } value
            ? value : throw new InvalidDataException();

    internal void Write(RecordsSnapshot snapshot)
    {
        if (_lease is null || snapshot.ReadOnly || snapshot.DetailsUnavailable) throw new InvalidOperationException();
        CheckPaths();
        var primary = TryRead(_path);
        if (primary is { Unidentifiable: true })
        {
            // Never rotate an unreadable primary into .bak over the last good backup.
            Quarantine();
            primary = null;
        }
        if (primary?.ReadOnly == true) throw new InvalidOperationException();
        AtomicWrite(_path, primary is not null ? _path + ".bak" : null, writer =>
        {
            void Row<T>(string type, T data) => writer.WriteLine(JsonSerializer.Serialize(
                new RecordLine(type, 1, JsonSerializer.SerializeToElement(data, Json)), Json));
            Row("settings", new Header(null, false, snapshot.RecordingSince,
                snapshot.FirstLiveDay, snapshot.BackfilledBefore, snapshot.LastImport, snapshot.Organizations, snapshot.LegacyHistoryDays));
            foreach (var row in snapshot.Days.OrderBy(row => row.Date)) Row("day", row);
            foreach (var row in snapshot.Receipts) Row("receipt", row);
            foreach (var row in snapshot.Hangar) Row("hangar", row);
            foreach (var row in snapshot.OrganizationHistory) Row("organization", row);
            foreach (var row in snapshot.Achievements) Row("achievement", row);
        });
    }

    internal static void AtomicWrite(string path, string? backup, Action<StreamWriter> write, Action? beforeCommit = null)
    {
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            {
                using var writer = new StreamWriter(file, new UTF8Encoding(false), leaveOpen: true);
                write(writer);
                writer.Flush();
                file.Flush(flushToDisk: true);
            }
            beforeCommit?.Invoke();
            if (backup is not null) File.Replace(temp, path, backup);
            else File.Move(temp, path, overwrite: true);
        }
        finally
        {
            try { File.Delete(temp); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private void CheckPaths(bool ships = false, string? projection = null)
    {
        for (var directory = new DirectoryInfo(Path.GetDirectoryName(_path)!); directory is not null; directory = directory.Parent)
            if (directory.Exists && directory.Attributes.HasFlag(FileAttributes.ReparsePoint)) throw new IOException();
        string[] paths = ships ? [ShipsPath, ShipsPath + ".bak"] : projection is not null
            ? [projection, projection + ".bak"]
            : [_path, _path + ".bak", _path + ".lock", ChoicePath, ChoiceRequiredPath, RoomCheckpointPath];
        foreach (var path in paths)
        {
            try { if (File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint)) throw new IOException(); }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }

    public void Dispose() => _lease?.Dispose();
}
