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
    bool BackgroundOnly = true, bool ReduceInGame = true, bool OfficialFleet = true);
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
            _ = Parse(doc);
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
            var bytes = JsonSerializer.SerializeToUtf8Bytes(doc, new JsonSerializerOptions { WriteIndented = true });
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
        Validate(v); return v;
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
