using System.Text.Json;
using StarBridge.Core.Profiles;

namespace StarBridge.HostRuntime.Account;

/// <summary>Optional page sections. A malformed one is left out; it never stops the page from opening.</summary>
internal static class ProfilePageSections
{
    private const int MaximumGroups = 32;

    internal static void AddTo(Dictionary<string, object?> page, PersonalProfileDocumentContract profile, bool editable)
    {
        if (profile.Salute is { } salute && Salute(salute) is { } count) page["salute"] = count;
        // The owner's page counts its own collection.
        if (!editable && profile.AchievementProgress is { } progress && Progress(progress) is { } groups)
            page["achievementProgress"] = groups;
    }

    private static object? Salute(JsonElement value) =>
        value.ValueKind == JsonValueKind.Object &&
        Number(value, "count") is { } count && Number(value, "thisWeek") is { } week && week <= count &&
        value.TryGetProperty("salutedToday", out var today) && today.ValueKind is JsonValueKind.True or JsonValueKind.False
            ? new { count, thisWeek = week, salutedToday = value.GetProperty("salutedToday").GetBoolean() } : null;

    private static object[]? Progress(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() > MaximumGroups) return null;
        var rows = new List<object>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var row in value.EnumerateArray())
        {
            if (row.ValueKind != JsonValueKind.Object || !row.TryGetProperty("groupId", out var id) ||
                id.ValueKind != JsonValueKind.String || id.GetString() is not { Length: > 0 and <= 64 } groupId ||
                !PersonalProfileShowcasePolicy.IsAchievementId(groupId) || !seen.Add(groupId) ||
                Number(row, "earned") is not { } earned || Number(row, "total") is not { } total ||
                total == 0 || earned > total) return null;
            rows.Add(new { groupId, earned, total });
        }
        return rows.ToArray();
    }

    private static long? Number(JsonElement owner, string name) =>
        owner.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.Number &&
        value.TryGetInt64(out var number) && number >= 0 ? number : null;
}
