using System.Net;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime;

internal abstract record CommandRefusal
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public Sanction? Sanction { get; init; }
}

internal sealed record Sanction(string RestrictionType,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] DateTimeOffset? ExpiresAt)
{
    // Never pass through server copy, URLs or extra fields. A missing date is
    // not equivalent to an explicitly permanent restriction.
    internal static async Task<Sanction?> ReadAsync(HttpResponseMessage response, CancellationToken token)
    {
        const int limit = 4096;
        if (response.StatusCode != HttpStatusCode.Forbidden) return null;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(3));
        try
        {
            if (response.Content.Headers.ContentLength > limit) return null;
            await using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
            var bytes = new byte[limit + 1];
            var length = await stream.ReadAtLeastAsync(bytes, bytes.Length, false, deadline.Token);
            if (length > limit) return null;
            using var document = JsonDocument.Parse(bytes.AsMemory(0, length));
            if (document.RootElement.ValueKind != JsonValueKind.Object) return null;
            JsonElement type = default, until = default;
            foreach (var field in document.RootElement.EnumerateObject())
            {
                if (field.NameEquals("restrictionType"))
                {
                    if (type.ValueKind != JsonValueKind.Undefined) return null;
                    type = field.Value;
                }
                if (field.NameEquals("expiresAt"))
                {
                    if (until.ValueKind != JsonValueKind.Undefined) return null;
                    until = field.Value;
                }
            }
            if (type.ValueKind != JsonValueKind.String || type.GetString() is not { } name ||
                name is not ("warning" or "chat_mute" or "profile_restriction" or
                    "room_creation_restriction" or "room_participation_restriction" or
                    "fleet_participation_restriction" or "ship_media_upload_restriction" or
                    "social_restriction" or "account_restriction")) return null;
            if (until.ValueKind == JsonValueKind.Null) return new(name, null);
            if (until.ValueKind != JsonValueKind.String || !until.TryGetDateTimeOffset(out var date))
                return null;
            var text = until.GetString()!;
            if (!text.EndsWith('Z') && text.LastIndexOfAny(['+', '-']) < 16) return null;
            return new(name, date.ToUniversalTime());
        }
        catch (Exception e) when (e is JsonException or IOException or HttpRequestException or
            InvalidOperationException or OperationCanceledException or NotSupportedException)
        {
            return null; // The HTTP rejection is already definitive.
        }
    }
}
