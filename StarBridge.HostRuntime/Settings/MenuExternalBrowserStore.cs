namespace StarBridge.HostRuntime.Settings;

using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

// Device-local choice for opening menu web pages in the default browser's
// small --app window (D346 option A). Deliberately NOT part of
// menu-preferences.v1.json: 0.7.3 reads that file strictly, and one extra
// field there would discard the whole menu settings file after a rollback.
// 0.7.3 never reads this file, so rolling back only loses the choice.
// No account, URL, browser data or window title is ever stored here.
internal sealed class MenuExternalBrowserStore(string dataRoot)
{
    internal const string FileName = "menu-external-browser.v1.json";
    internal static readonly string[] Modes = ["unset", "builtin", "external"];
    internal sealed record Bounds(int X, int Y, int Width, int Height);
    internal sealed record Snapshot(string Mode = "unset", bool FallbackNoticeShown = false, Bounds? WindowBounds = null);
    internal static Snapshot Default { get; } = new();

    private static readonly string[] Known = ["schemaVersion", "mode", "fallbackNoticeShown", "bounds"];
    private readonly string _path = Path.Combine(Path.GetFullPath(dataRoot), FileName);
    private readonly object _gate = new();

    internal Snapshot Read()
    {
        lock (_gate) return Load().Value;
    }

    // For the bridge: a file that cannot be read right now or that a newer
    // version wrote is an error, never "not chosen yet" (the menu would ask
    // again and fail to save on every opening).
    internal Snapshot ReadStrict()
    {
        lock (_gate)
        {
            var (value, _, state) = Load();
            if (state == LoadState.Unreadable) throw Unavailable();
            if (state == LoadState.Newer)
                throw new ApplicationPreferencesException("menuExternalBrowser.newer_file", "Saved by a newer version");
            return value;
        }
    }

    // Patch fields are validated before any disk access; a rejected patch
    // never rewrites the file. Unknown fields a later version wrote are kept.
    internal Snapshot Update(JsonElement patch)
    {
        var mode = (string?)null; var notice = (bool?)null; var bounds = (Bounds?)null; var hasBounds = false;
        if (patch.ValueKind != JsonValueKind.Object) throw Invalid();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var field in patch.EnumerateObject())
        {
            if (!seen.Add(field.Name)) throw Invalid();
            switch (field.Name)
            {
                case "mode": mode = ParseMode(field.Value) ?? throw Invalid(); break;
                case "fallbackNoticeShown":
                    if (field.Value.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) throw Invalid();
                    notice = field.Value.GetBoolean(); break;
                case "bounds":
                    hasBounds = true;
                    if (field.Value.ValueKind != JsonValueKind.Null && (bounds = ParseBounds(field.Value)) is null) throw Invalid();
                    break;
                default: throw Invalid();
            }
        }
        if (seen.Count == 0) throw Invalid();
        lock (_gate)
        {
            FileStream ownership;
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
                ownership = new FileStream(_path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { throw Unavailable(); }
            using (ownership)
            {
                var (old, extra, state) = Load();
                // A file we could not read right now (e.g. a scanner holds it)
                // or one a newer version wrote is never replaced by defaults.
                if (state == LoadState.Unreadable) throw Unavailable();
                if (state == LoadState.Newer)
                    throw new ApplicationPreferencesException("menuExternalBrowser.newer_file", "Saved by a newer version");
                var next = new Snapshot(mode ?? old.Mode, notice ?? old.FallbackNoticeShown, hasBounds ? bounds : old.WindowBounds);
                try { Write(next, extra); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { throw Unavailable(); }
                return next;
            }
        }
    }

    private enum LoadState { Missing, Valid, Corrupt, Newer, Unreadable }

    private (Snapshot Value, JsonObject Extra, LoadState State) Load()
    {
        (Snapshot, JsonObject, LoadState) Empty(LoadState state) => (Default, new JsonObject(), state);
        string text;
        try
        {
            if (!File.Exists(_path)) return Empty(LoadState.Missing);
            if (new FileInfo(_path).Length is 0 or > MaxBytes) return Empty(LoadState.Corrupt);
            text = File.ReadAllText(_path);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return Empty(LoadState.Unreadable); }
        try
        {
            using var document = JsonDocument.Parse(text);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return Empty(LoadState.Corrupt);
            var fields = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
            foreach (var field in root.EnumerateObject())
                if (!fields.TryAdd(field.Name, field.Value)) return Empty(LoadState.Corrupt);
            if (!fields.TryGetValue("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                !version.TryGetInt32(out var schema) || schema < 1) return Empty(LoadState.Corrupt);
            if (schema > 1) return Empty(LoadState.Newer);
            var mode = fields.TryGetValue("mode", out var rawMode) ? ParseMode(rawMode) : "unset";
            bool? notice = !fields.TryGetValue("fallbackNoticeShown", out var rawNotice) ? false
                : rawNotice.ValueKind is JsonValueKind.True or JsonValueKind.False ? rawNotice.GetBoolean() : null;
            Bounds? bounds = null;
            var boundsValid = !fields.TryGetValue("bounds", out var rawBounds) || rawBounds.ValueKind == JsonValueKind.Null ||
                (bounds = ParseBounds(rawBounds)) is not null;
            if (mode is null || notice is null || !boundsValid) return Empty(LoadState.Corrupt);
            var extra = new JsonObject();
            foreach (var (name, node) in fields)
                if (!Known.Contains(name)) extra[name] = JsonNode.Parse(node.GetRawText());
            return (new(mode, notice.Value, bounds), extra, LoadState.Valid);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or FormatException)
        { return Empty(LoadState.Corrupt); }
    }

    private const int MaxBytes = 8192;
    // Keep the saved text close to what a later version wrote, so preserved
    // fields do not grow past MaxBytes through escaping.
    private static readonly JsonWriterOptions WriterOptions = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    private static string? ParseMode(JsonElement value) =>
        value.ValueKind == JsonValueKind.String && Modes.Contains(value.GetString()) ? value.GetString() : null;

    internal static Bounds? ParseBounds(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Object) return null;
        var fields = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var field in value.EnumerateObject())
        {
            if (field.Name is not ("x" or "y" or "width" or "height") || fields.ContainsKey(field.Name) ||
                field.Value.ValueKind != JsonValueKind.Number || !field.Value.TryGetInt32(out var number)) return null;
            fields[field.Name] = number;
        }
        if (fields.Count != 4) return null;
        var result = new Bounds(fields["x"], fields["y"], fields["width"], fields["height"]);
        return result.X is >= -32768 and <= 32768 && result.Y is >= -32768 and <= 32768 &&
            result.Width is >= 200 and <= 16384 && result.Height is >= 200 and <= 16384 ? result : null;
    }

    internal static Dictionary<string, object?> Payload(Snapshot value) => new()
    {
        ["schemaVersion"] = 1,
        ["mode"] = value.Mode,
        ["fallbackNoticeShown"] = value.FallbackNoticeShown,
        ["bounds"] = value.WindowBounds is { } b ? new Dictionary<string, int> { ["x"] = b.X, ["y"] = b.Y, ["width"] = b.Width, ["height"] = b.Height } : null
    };

    private void Write(Snapshot value, JsonObject extra)
    {
        byte[] Bytes(bool withExtra)
        {
            var document = JsonSerializer.SerializeToNode(Payload(value))!.AsObject();
            if (withExtra) foreach (var (name, node) in extra) document[name] = node?.DeepClone();
            using var buffer = new MemoryStream();
            using (var writer = new Utf8JsonWriter(buffer, WriterOptions)) document.WriteTo(writer);
            return buffer.ToArray();
        }
        // Never write a file this version would then refuse to read.
        var bytes = Bytes(true);
        if (bytes.Length > MaxBytes) bytes = Bytes(false);
        var temporary = _path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            {
                file.Write(bytes);
                file.Flush(true);
            }
            File.Move(temporary, _path, true);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }

    private static ApplicationPreferencesException Invalid() =>
        new("menuExternalBrowser.invalid", "Invalid external browser preference");

    private static ApplicationPreferencesException Unavailable() =>
        new("menuExternalBrowser.unavailable", "External browser preference storage busy", true);
}
