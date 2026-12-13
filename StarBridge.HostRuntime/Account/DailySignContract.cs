using System.Globalization;
using System.Text.Json;
using StarBridge.HostRuntime.Profiles;

namespace StarBridge.HostRuntime.Account;

internal sealed record DailySignRequest(string Route, object Body, string? OperationId = null, string? SignId = null)
{
    internal static DailySignRequest Read() => new("read", new { schemaVersion = 1 });
    internal static DailySignRequest Detail(string signId) => new("detail", new { schemaVersion = 1, signId }, SignId: signId);
    internal static DailySignRequest Probabilities() => new("probabilities", new { schemaVersion = 1 });

    internal static DailySignRequest Draw(string expectedDay, bool hasLocalHangar)
    {
        var operationId = Guid.NewGuid().ToString("N");
        return new("draw", new { schemaVersion = 1, operationId, expectedDay, hasLocalHangar }, operationId);
    }

    internal static DailySignRequest Vehicle(string expectedDay, string signId, string shipKey)
    {
        var operationId = Guid.NewGuid().ToString("N");
        return new("vehicle", new { schemaVersion = 1, operationId, expectedDay, signId, shipKey }, operationId, signId);
    }

    internal DailySignReply TransportFailure() => new("unavailable",
        OperationId is null ? null : "ACTIVITY_WRITE_RESULT_UNKNOWN");
}

internal sealed record DailySignReply(
    string Status, string? Code = null, JsonElement? Time = null, JsonElement? Sign = null,
    JsonElement? Probabilities = null, bool Conflict = false, bool BadRequest = false)
{
    internal bool WriteUnknown => Status == "unavailable" && Code == "ACTIVITY_WRITE_RESULT_UNKNOWN";

    internal static DailySignReply Parse(JsonElement root, DailySignRequest request)
    {
        LocalPersonalProfileStore.RejectDuplicates(root);
        Require(root.ValueKind == JsonValueKind.Object && Integer(root, "schemaVersion") == 1);
        if (request.Route == "probabilities")
        {
            PositiveVersion(root, "wordbookVersion");
            foreach (var table in new[] { "rarities", "nonQuantumFortunes", "quantumFortunes" })
            {
                var rows = Field(root, table, JsonValueKind.Array).EnumerateArray().ToArray();
                var keys = new HashSet<string>(StringComparer.Ordinal);
                var total = 0;
                foreach (var row in rows)
                {
                    Require(keys.Add(Text(row, "key")));
                    var percent = Integer(row, "percent");
                    Require(percent is >= 0 and <= 100 && total + percent <= 100);
                    total += percent;
                }
                Require(total == 100);
            }
            return new("ok", Probabilities: root.Clone());
        }

        if (request.OperationId is { } operationId) Require(Text(root, "operationId") == operationId);
        var time = Field(root, "time", JsonValueKind.Object);
        _ = Instant(time, "serverTime");
        _ = Date(time, "beijingDate");
        _ = Instant(time, "nextResetAt");
        var sign = Field(root, "sign", JsonValueKind.Object, nullable: true);
        if (sign.ValueKind == JsonValueKind.Null)
        {
            Require(request.SignId is null);
            return new("ok", Time: time.Clone());
        }
        var signId = Text(sign, "signId");
        Require(IsSignId(signId) && (request.SignId is null || signId.Equals(request.SignId, StringComparison.OrdinalIgnoreCase)));
        _ = Date(sign, "signDate");
        _ = Instant(sign, "createdAt");
        PositiveVersion(sign, "algorithmVersion");
        PositiveVersion(sign, "wordbookVersion");
        PositiveVersion(sign, "shipVersion");
        ValidateOutcome(Field(sign, "outcome", JsonValueKind.Object));
        ValidateVehicle(Field(sign, "vehicle", JsonValueKind.Object));
        return new("ok", Time: time.Clone(), Sign: sign.Clone());
    }

    private static void ValidateOutcome(JsonElement outcome)
    {
        foreach (var field in new[] { "rarityKey", "fortuneKey" })
            _ = Text(outcome, field);
        _ = Field(outcome, "descriptionKey", JsonValueKind.String, nullable: true);
        _ = Field(outcome, "luckyNumber", JsonValueKind.String, nullable: true);
        _ = Field(outcome, "performanceKey", JsonValueKind.String, nullable: true);
        _ = Seed(outcome, "presentationSeed");
        var nickname = Field(outcome, "nickname", JsonValueKind.Object);
        foreach (var field in new[] { "prefixKey", "identityKey", "quantumKey" })
            _ = Field(nickname, field, JsonValueKind.String, nullable: true);
        foreach (var field in new[] { "good", "bad" })
        {
            foreach (var action in Field(outcome, field, JsonValueKind.Array).EnumerateArray())
            {
                _ = Text(action, "key");
                _ = Field(action, "roomTag", JsonValueKind.String, nullable: true);
            }
        }
        ValidateStrings(outcome, "gameplayTags");
        ValidateStrings(outcome, "itemKeys");

        var hour = Field(outcome, "luckyHour", JsonValueKind.Object, nullable: true);
        if (hour.ValueKind == JsonValueKind.Null) return;
        if (hour.TryGetProperty("eventKey", out var eventKey) && eventKey.ValueKind == JsonValueKind.String)
            return;
        var start = Integer(hour, "startMinute");
        var end = Integer(hour, "endMinute");
        Require(start >= 0 && start < end && end <= 1440);
    }

    private static void ValidateVehicle(JsonElement vehicle)
    {
        var key = Field(vehicle, "shipKey", JsonValueKind.String, nullable: true);
        if (Text(vehicle, "state") == "PENDING_LOCAL")
        {
            Require(key.ValueKind == JsonValueKind.Null);
            _ = Seed(vehicle, "localSeed");
            _ = Instant(vehicle, "expiresAt");
            ValidateStrings(vehicle, "gameplayTags");
        }
        else
        {
            Require(Text(vehicle, "state") == "SELECTED" && key.ValueKind == JsonValueKind.String &&
                key.GetString() is { Length: > 8 } shipKey && shipKey.StartsWith("catalog-", StringComparison.Ordinal));
        }
    }

    internal static string? ErrorCode(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) return null;
        LocalPersonalProfileStore.RejectDuplicates(root);
        foreach (var name in new[] { "code", "error" })
        {
            if (root.TryGetProperty(name, out var field) && field.ValueKind == JsonValueKind.String &&
                field.GetString() is { Length: > 0 and <= 64 } code &&
                code.All(c => c is (>= 'A' and <= 'Z') or (>= '0' and <= '9') or '_'))
                return code;
        }
        return null;
    }

    internal static bool IsSignId(string value) => Guid.TryParseExact(value, "D", out _);

    internal static bool TryDate(string? value, out DateOnly date) =>
        DateOnly.TryParseExact(value, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out date);

    internal static DateOnly Date(JsonElement root, string name) =>
        TryDate(Text(root, name), out var date) ? date : throw new JsonException("Invalid daily sign date.");

    internal static DateTimeOffset Instant(JsonElement root, string name)
    {
        var value = Field(root, name, JsonValueKind.String);
        return value.GetString()!.EndsWith('Z') && value.TryGetDateTimeOffset(out var time)
            ? time : throw new JsonException("Invalid daily sign timestamp.");
    }

    internal static ulong Seed(JsonElement root, string name)
    {
        var text = Text(root, name);
        return text.Length == 16 && ulong.TryParse(text, NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out var seed)
            ? seed : throw new JsonException("Invalid daily sign seed.");
    }

    private static void ValidateStrings(JsonElement root, string name) =>
        Require(Field(root, name, JsonValueKind.Array).EnumerateArray().All(v =>
            v.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(v.GetString())));

    private static void PositiveVersion(JsonElement root, string name) => Require(Integer(root, name) > 0);

    private static int Integer(JsonElement root, string name) =>
        Field(root, name, JsonValueKind.Number).TryGetInt32(out var value)
            ? value : throw new JsonException("Invalid daily sign integer.");

    private static string Text(JsonElement root, string name) =>
        Field(root, name, JsonValueKind.String).GetString() is { Length: > 0 } value
            ? value : throw new JsonException("Invalid daily sign text.");

    private static JsonElement Field(JsonElement root, string name, JsonValueKind kind, bool nullable = false)
    {
        if (root.ValueKind == JsonValueKind.Object && root.TryGetProperty(name, out var value) &&
            (value.ValueKind == kind || (nullable && value.ValueKind == JsonValueKind.Null))) return value;
        throw new JsonException("Invalid daily sign response field.");
    }

    private static void Require(bool valid)
    {
        if (!valid) throw new JsonException("Invalid daily sign response.");
    }
}
