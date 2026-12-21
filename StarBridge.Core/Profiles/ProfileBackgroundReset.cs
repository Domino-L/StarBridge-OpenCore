using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace StarBridge.Core.Profiles;

public sealed record ProfileBackgroundReset(string PreviousWallpaperId, string SetId);

// Read the optional notice independently so a wrong JSON type cannot reject the page.
internal sealed class ProfileBackgroundResetConverter : JsonConverter<ProfileBackgroundReset>
{
    public override ProfileBackgroundReset? Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
    {
        using var document = JsonDocument.ParseValue(ref reader);
        var value = document.RootElement;
        if (value.ValueKind != JsonValueKind.Object) return null;
        try
        {
            string? previous = null, set = null;
            foreach (var field in value.EnumerateObject())
            {
                if (field.NameEquals("previousWallpaperId"))
                {
                    if (previous != null || field.Value.ValueKind != JsonValueKind.String) return null;
                    previous = field.Value.GetString();
                }
                else if (field.NameEquals("setId"))
                {
                    if (set != null || field.Value.ValueKind != JsonValueKind.String) return null;
                    set = field.Value.GetString();
                }
            }
            return previous is { Length: > 0 and <= 80 } and not "none" &&
                   Regex.IsMatch(previous, @"\A[a-z0-9][a-z0-9-]*\z") &&
                   set is { Length: > 0 and <= 100 } &&
                   Regex.IsMatch(set, @"\Awallpapers\.[a-z0-9][a-z0-9._-]*\z")
                ? new(previous, set) : null;
        }
        catch (InvalidOperationException) { return null; } // Invalid escaped Unicode.
    }

    public override void Write(Utf8JsonWriter writer, ProfileBackgroundReset value, JsonSerializerOptions options) =>
        JsonSerializer.Serialize(writer, value, options);
}
