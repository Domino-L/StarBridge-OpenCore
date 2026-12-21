using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
namespace StarBridge.HostRuntime.Notifications;

// WPF scope bit 2 means community members, not RSI official-fleet membership.
// 0.7.3 (user: "windows提醒默认是需要都开的"; online/offline are reminder cards only): cards and
// the offline card default on. A key the user saved keeps its value, so an explicit off stays off.
// 0.7.4 TODO 75 (user 11-22 "主舰队默认开"; 11-23 rule: new audiences default on): main fleet
// members are their own key, separate from scope bit 2. Never saved means on; a saved value stays.
// 0.7.4 D564 (12-03): a scope never saved defaults to community members + friends (2|4 = 6); a saved scope stays.
internal sealed record PlayerActivityPreferences(bool Enabled = true, int Scope = 6, int Position = 3,
    bool Online = true, bool Offline = true, bool StartedGame = true, bool StoppedGame = false,
    bool BackgroundOnly = true, bool ReduceInGame = true, bool OfficialFleet = true,
    PlayerActivityTargetRule[]? TargetRules = null)
{
    internal PlayerActivityTargetRule[] Rows(bool fleet)
    {
        PlayerActivityTargetRule Default(string kind, bool enabled) =>
            new(kind, null, enabled, Online, Offline, StartedGame, StoppedGame);
        var saved = TargetRules ?? [];
        // The legacy audience switches are also writable by older Hosts.
        PlayerActivityTargetRule Row(string kind, bool enabled) =>
            saved.FirstOrDefault(r => r.Kind == kind) is { } known
                ? known with { Enabled = enabled } : Default(kind, enabled);
        List<PlayerActivityTargetRule> rows = [Row("allFriends", (Scope & 4) != 0), Row("allOrganizations", (Scope & 2) != 0)];
        if (fleet) rows.Add(Row("officialFleet", OfficialFleet));
        foreach (var rule in saved)
            if (rule.Kind is "organization" or "person") rows.Add(rule);
            else if (rule.Kind == "currentRoom") rows.Add(rule with { Enabled = (Scope & 1) != 0 });
        if ((Scope & 1) != 0 && saved.All(r => r.Kind != "currentRoom")) rows.Add(Default("currentRoom", true));
        return rows.ToArray();
    }
}

internal sealed record PlayerActivityTargetRule(string Kind, string? Id, bool Enabled, bool Online,
    bool Offline, bool StartedGame, bool StoppedGame)
{
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) {
        DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull
    };

    // Ignore future properties, but never accept missing booleans or ambiguous overrides.
    internal static PlayerActivityTargetRule[] Parse(JsonElement array)
    {
        if (array.ValueKind != JsonValueKind.Array || array.GetArrayLength() > 300) throw new FormatException();
        var seen = new HashSet<(string, string?)>();
        var rows = new List<PlayerActivityTargetRule>();
        foreach (var row in array.EnumerateArray())
        {
            var kind = row.GetProperty("kind").GetString();
            var id = row.TryGetProperty("id", out var field) ? field.GetString() : null;
            if (kind is not ("allFriends" or "allOrganizations" or "currentRoom" or "officialFleet" or "person" or "organization") ||
                (kind is "person" or "organization" ? id is not { Length: 64 } || !id.All(char.IsAsciiHexDigitLower) : id != null) ||
                !seen.Add((kind, id))) throw new FormatException();
            rows.Add(new(kind, id, row.GetProperty("enabled").GetBoolean(), row.GetProperty("online").GetBoolean(),
                row.GetProperty("offline").GetBoolean(), row.GetProperty("startedGame").GetBoolean(),
                row.GetProperty("stoppedGame").GetBoolean()));
        }
        if (!seen.Contains(("allFriends", null)) || !seen.Contains(("allOrganizations", null))) throw new FormatException();
        return rows.ToArray();
    }
}
internal sealed record PlayerActivityChoice(string Id, string Name, string? Code = null, int? MemberCount = null);
internal sealed record PlayerActivityDirectory(PlayerActivityChoice[]? Organizations = null, PlayerActivityChoice[]? Friends = null);
internal sealed record PlayerActivityPreferencesSnapshot(string Revision, PlayerActivityPreferences Value,
    bool DoNotDisturb = false, int CooldownSeconds = 60);
internal sealed class PlayerActivityPreferencesConflictException : IOException;

// Caller supplies the verified WPF settings root and enforces single-writer ownership.
// No legacy-directory search or automatic migration. Unknown fields survive updates.
internal sealed class PlayerActivityPreferencesStore
{
    private readonly string _root, _path, _fleetPath;
    private readonly object _gate = new();
    public PlayerActivityPreferencesStore(string settingsRoot)
    {
        if (!Path.IsPathFullyQualified(settingsRoot)) throw new ArgumentException(nameof(settingsRoot));
        _root = Path.GetFullPath(settingsRoot);
        _path = Path.Combine(_root, "notification.settings.json");
        // TODO 75 R1 P2-5: the main fleet key lives in its own file. The WPF fallback settings page
        // rewrites notification.settings.json as a whole record and would drop an unknown key there.
        _fleetPath = Path.Combine(_root, "player-activity-official-fleet.json");
    }
    public PlayerActivityPreferencesSnapshot Read()
    {
        lock (_gate)
        {
            var (revision, doc) = ReadDocument();
            var (fleet, fleetRevision) = ReadOfficialFleetState();
            return Snapshot(Combine(revision, fleetRevision), doc, Parse(doc) with { OfficialFleet = fleet });
        }
    }
    // writeOfficialFleet: false when the caller (an older client) did not send the main fleet key;
    // the stored value, or the default when never saved, is kept untouched.
    public PlayerActivityPreferencesSnapshot Save(PlayerActivityPreferences value, string expectedRevision, Action? ensureCurrent = null,
        bool writeOfficialFleet = false)
    {
        Validate(value);
        lock (_gate)
        {
            ensureCurrent?.Invoke();
            var (mainRevision, doc) = ReadDocument();
            var prior = Parse(doc);
            var (_, fleetRevision) = ReadOfficialFleetState();
            if (Combine(mainRevision, fleetRevision) != expectedRevision) throw new PlayerActivityPreferencesConflictException();
            doc["EnablePlayerActivityNotifications"] = value.Enabled;
            doc["PlayerActivityScope"] = value.Scope;
            doc["PlayerActivityPosition"] = value.Position;
            doc["NotifyPlayerOnline"] = value.Online;
            doc["NotifyPlayerOffline"] = value.Offline;
            doc["NotifyPlayerStartedGame"] = value.StartedGame;
            doc["NotifyPlayerStoppedGame"] = value.StoppedGame;
            doc["PlayerActivityBackgroundOnly"] = value.BackgroundOnly;
            doc["ReducePlayerActivityNotificationsInGame"] = value.ReduceInGame;
            if (value.TargetRules is { } rows)
            {
                if (!writeOfficialFleet && prior.TargetRules?.FirstOrDefault(r => r.Kind == "officialFleet") is { } fleet &&
                    rows.All(r => r.Kind != "officialFleet"))
                {
                    rows = [.. rows, fleet];
                    value = value with { TargetRules = rows };
                }
                var node = JsonSerializer.SerializeToNode(rows, PlayerActivityTargetRule.Json)!;
                PlayerActivityTargetRule.Parse(JsonSerializer.SerializeToElement(node));
                doc["PlayerActivityTargetRules"] = node;
            }
            else if (prior.TargetRules != null)
            {
                // A legacy edit only changes the axes it can express. Keep individual exceptions.
                var updated = prior.TargetRules.Select(row => row with {
                    Enabled = row.Kind switch {
                        "allFriends" => (value.Scope & 4) != 0,
                        "allOrganizations" => (value.Scope & 2) != 0,
                        "currentRoom" => (value.Scope & 1) != 0,
                        "officialFleet" when writeOfficialFleet => value.OfficialFleet,
                        _ => row.Enabled
                    },
                    Online = value.Online == prior.Online ? row.Online : value.Online,
                    Offline = value.Offline == prior.Offline ? row.Offline : value.Offline,
                    StartedGame = value.StartedGame == prior.StartedGame ? row.StartedGame : value.StartedGame,
                    StoppedGame = value.StoppedGame == prior.StoppedGame ? row.StoppedGame : value.StoppedGame
                }).ToList();
                if ((value.Scope & 1) != 0 && updated.All(r => r.Kind != "currentRoom"))
                    updated.Add(new("currentRoom", null, true, value.Online, value.Offline, value.StartedGame, value.StoppedGame));
                doc["PlayerActivityTargetRules"] = JsonSerializer.SerializeToNode(updated, PlayerActivityTargetRule.Json);
                value = value with { TargetRules = updated.ToArray() };
            }
            // Compact encoding keeps 100 organizations plus 100 people within the legacy file limit.
            var bytes = JsonSerializer.SerializeToUtf8Bytes(doc);
            if (bytes.Length > 65536) throw new InvalidDataException();
            ensureCurrent?.Invoke();
            CheckPaths(); Directory.CreateDirectory(_root);
            var temp = Path.Combine(_root, ".player-activity-" + Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
                { file.Write(bytes); file.Flush(true); }
                CheckPaths();
                if (Combine(ReadDocument().Revision, ReadOfficialFleetState().Revision) != expectedRevision)
                    throw new PlayerActivityPreferencesConflictException();
                ensureCurrent?.Invoke();
                File.Move(temp, _path, overwrite: true);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
            if (writeOfficialFleet) WriteOfficialFleet(value.OfficialFleet);
            var (savedFleet, savedFleetRevision) = ReadOfficialFleetState();
            return Snapshot(Combine(Hash(bytes), savedFleetRevision), doc, value with { OfficialFleet = savedFleet });
        }
    }
    private static PlayerActivityPreferencesSnapshot Snapshot(string revision, JsonObject doc, PlayerActivityPreferences value) =>
        new(revision, value, Bool(doc,"DoNotDisturb",false), Math.Clamp(Int(doc,"NotificationCooldownSeconds",60),0,3600));
    private (string Revision, JsonObject Document) ReadDocument()
    {
        CheckPaths(); byte[] bytes;
        try
        {
            using var file = new FileStream(_path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (file.Length is <= 0 or > 65536) throw new InvalidDataException();
            bytes = new byte[checked((int)file.Length)]; file.ReadExactly(bytes);
        }
        catch (FileNotFoundException) { return ("missing", new()); }
        catch (DirectoryNotFoundException) { return ("missing", new()); }
        try
        {
            using var parsed = JsonDocument.Parse(bytes);
            if (parsed.RootElement.ValueKind != JsonValueKind.Object) throw new InvalidDataException();
            var keys = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in parsed.RootElement.EnumerateObject())
                if (!keys.Add(property.Name)) throw new InvalidDataException();
            return (Hash(bytes), JsonNode.Parse(bytes) as JsonObject ?? throw new InvalidDataException());
        }
        catch (JsonException e) { throw new InvalidDataException("Invalid preferences document.", e); }
    }
    internal const string OfficialFleetKey = "NotifyOfficialFleetActivity";
    // One revision for both files (R2 P2-2): switching only the main fleet key changes it, so a stale
    // editor cannot save over it and the activity runtime resets. Both missing keeps "missing".
    private static string Combine(string main, string fleet) => main == "missing" && fleet == "missing"
        ? "missing" : Hash(System.Text.Encoding.UTF8.GetBytes(main + "|" + fleet));
    private (bool Value, string Revision) ReadOfficialFleetState()
    {
        var value = ReadOfficialFleet(out var bytes);
        return (value, bytes is null ? "missing" : Hash(bytes));
    }
    // Never saved (no file) means on. A corrupt file is a storage failure, never a guess.
    private bool ReadOfficialFleet(out byte[]? raw)
    {
        raw = null;
        CheckPaths(); Check(_fleetPath, false); byte[] bytes;
        try
        {
            using var file = new FileStream(_fleetPath, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (file.Length is <= 0 or > 4096) throw new InvalidDataException();
            bytes = new byte[checked((int)file.Length)]; file.ReadExactly(bytes);
        }
        catch (FileNotFoundException) { return true; }
        catch (DirectoryNotFoundException) { return true; }
        raw = bytes;
        try
        {
            using var parsed = JsonDocument.Parse(bytes);
            var root = parsed.RootElement;
            if (root.ValueKind != JsonValueKind.Object || root.EnumerateObject().Count() != 1 ||
                !root.TryGetProperty(OfficialFleetKey, out var value) || value.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                throw new InvalidDataException();
            return value.GetBoolean();
        }
        catch (JsonException e) { throw new InvalidDataException("Invalid main fleet preference.", e); }
    }
    private void WriteOfficialFleet(bool value)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, bool> { [OfficialFleetKey] = value });
        CheckPaths(); Check(_fleetPath, false);
        var temp = Path.Combine(_root, ".player-activity-fleet-" + Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            { file.Write(bytes); file.Flush(true); }
            CheckPaths(); Check(_fleetPath, false);
            File.Move(temp, _fleetPath, overwrite: true);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }
    private static PlayerActivityPreferences Parse(JsonObject d)
    {
        var v = new PlayerActivityPreferences(Bool(d,"EnablePlayerActivityNotifications",true),
            Int(d,"PlayerActivityScope",6),Int(d,"PlayerActivityPosition",3),
            Bool(d,"NotifyPlayerOnline",true),Bool(d,"NotifyPlayerOffline",true),
            Bool(d,"NotifyPlayerStartedGame",true),Bool(d,"NotifyPlayerStoppedGame",false),
            Bool(d,"PlayerActivityBackgroundOnly",true),Bool(d,"ReducePlayerActivityNotificationsInGame",true));
        Validate(v);
        if (!d.TryGetPropertyValue("PlayerActivityTargetRules", out var rows)) return v;
        try { return v with { TargetRules = PlayerActivityTargetRule.Parse(JsonSerializer.SerializeToElement(rows)) }; }
        catch (Exception e) when (e is FormatException or InvalidOperationException or KeyNotFoundException or JsonException)
        { throw new InvalidDataException("Invalid activity rules.", e); }
    }
    private static bool Bool(JsonObject d,string key,bool fallback) => !d.ContainsKey(key) ? fallback :
        d[key] is JsonValue n && n.TryGetValue<bool>(out var v) ? v : throw new InvalidDataException();
    private static int Int(JsonObject d,string key,int fallback) => !d.ContainsKey(key) ? fallback :
        d[key] is JsonValue n && n.TryGetValue<int>(out var v) ? v : throw new InvalidDataException();
    private static void Validate(PlayerActivityPreferences v)
    { if (v.Scope is < 0 or > 7 || v.Position is < 0 or > 3) throw new InvalidDataException(); }
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));
    private void CheckPaths()
    {
        for (var d = new DirectoryInfo(_root); d is not null; d = d.Parent) Check(d.FullName, true);
        Check(_path, false);
    }
    private static void Check(string path, bool directory)
    {
        try
        {
            var a = File.GetAttributes(path);
            if ((a & FileAttributes.ReparsePoint) != 0 || ((a & FileAttributes.Directory) != 0) != directory)
                throw new IOException("Unsupported settings path.");
        }
        catch (FileNotFoundException) { }
        catch (DirectoryNotFoundException) { }
    }
}
