namespace StarBridge.HostRuntime.Notifications;

using System.Text.Json;
using StarBridge.NativeBridge;

/// One fresh SCM Core group or room message: the space, its name if a list read
/// named it, and the newest message text (shown only with full-content previews).
internal sealed record SpaceMessageFresh(string Key, string? Name, bool Party, string Text);

// D413: SCM Core group and room chat messages, the Core counterpart of the private
// message observer. Observes only completed socialSpaces.read pages: lists (for the
// names) and histories (for each space's newest sequence). Only a passive one-message
// check (the client's background read after a Core chat hint) can be fresh; the open
// page's own history reads just move the high-water mark, so what the user saw never
// sounds later. The first sight of a space is the baseline. Own messages, messages
// already read elsewhere and anything older than two minutes stay quiet. Keeps keys,
// names and numbers only; never fetches.
internal sealed class SpaceMessageObserver(TimeProvider? time = null)
{
    internal static readonly TimeSpan RecentWindow = TimeSpan.FromMinutes(2);
    private const int MaxSpaces = 256;
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly Dictionary<string, long> _latest = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _names = new(StringComparer.Ordinal);
    private string? _owner;
    private long _generation;
    internal SpaceMessageFresh? Fresh { get; private set; }

    internal void Reset() { _owner = null; _latest.Clear(); _names.Clear(); Fresh = null; }

    internal static bool Handles(BridgeEnvelope request) =>
        request.Name == Account.AccountBridgeRequestNames.ReadCoreSpaces &&
        request.Payload.ValueKind == JsonValueKind.Object &&
        request.Payload.TryGetProperty("operation", out var operation) && operation.ValueKind == JsonValueKind.String &&
        operation.GetString() is "list" or "history";

    internal static bool IsPassive(BridgeEnvelope request) =>
        request.Payload.ValueKind == JsonValueKind.Object &&
        request.Payload.TryGetProperty("passive", out var passive) && passive.ValueKind == JsonValueKind.True;

    internal bool Observe(BridgeEnvelope request, BridgeEnvelope response, long generation)
    {
        Fresh = null;
        if (!Handles(request) || request.SessionGeneration != generation) return false;
        if (request.AccountContext is null) { Reset(); return false; }
        var owner = JsonSerializer.Serialize(request.AccountContext);
        if (_owner != owner || _generation != generation) { Reset(); _owner = owner; _generation = generation; }
        if (response.Status != "ok" || response.AccountContext != request.AccountContext ||
            response.SessionGeneration != generation) return false;
        try {
            var data = response.Payload.GetProperty("data");
            if (request.Payload.GetProperty("operation").GetString() == "list") {
                var items = data.GetProperty("items");
                if (items.ValueKind != JsonValueKind.Array || items.GetArrayLength() > 100) throw new JsonException();
                foreach (var row in items.EnumerateArray()) {
                    var name = row.GetProperty("name").GetString();
                    if (name is not { Length: > 0 and <= 64 }) throw new JsonException();
                    if (_names.Count < MaxSpaces || _names.ContainsKey(Key(row))) _names[Key(row)] = name;
                }
                return false;
            }
            var key = Key(request.Payload);
            var latest = data.GetProperty("latestSequence").GetInt64();
            var lastRead = data.GetProperty("lastReadSequence").GetInt64();
            var actor = data.GetProperty("actorId").GetInt64();
            var messages = data.GetProperty("messages");
            if (latest < 0 || lastRead < 0 || messages.ValueKind != JsonValueKind.Array) throw new JsonException();
            var known = _latest.TryGetValue(key, out var previous);
            if (known || _latest.Count < MaxSpaces) _latest[key] = Math.Max(previous, latest);
            // Only the background check sounds; it asks for exactly the newest message.
            if (!known || !IsPassive(request) || latest <= previous || latest <= lastRead ||
                messages.GetArrayLength() != 1) return false;
            var message = messages[0];
            if (message.GetProperty("sequence").GetInt64() != latest ||
                message.GetProperty("senderId").GetInt64() == actor ||
                message.TryGetProperty("retracted", out var retracted) && retracted.ValueKind == JsonValueKind.True ||
                message.GetProperty("createdAt").GetDateTimeOffset() < _time.GetUtcNow() - RecentWindow) return false;
            var text = message.GetProperty("body").GetString() ?? "";
            if (text.Length > 1000) throw new JsonException();
            Fresh = new(key, _names.GetValueOrDefault(key), key.StartsWith("PARTY:", StringComparison.Ordinal), text);
            return true;
        } catch (Exception e) when (e is JsonException or InvalidOperationException or KeyNotFoundException or FormatException) {
            return false;
        }
    }

    private static string Key(JsonElement row)
    {
        var kind = row.GetProperty("kind").GetString();
        var key = row.GetProperty("spaceKey").GetString();
        if (kind is not ("GROUP" or "PARTY") || key is not { Length: > 0 and <= 32 }) throw new JsonException();
        return kind + ":" + key;
    }
}
