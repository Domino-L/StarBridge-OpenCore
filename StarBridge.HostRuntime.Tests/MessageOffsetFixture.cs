using System.Text.Json;
using System.Text.Json.Nodes;

// Vary only the optional field in the local Java response. Check the projected
// bridge row, including omission on old servers and on malformed values.
internal sealed class MessageOffsetFixture
{
    private const string Field = "senderUtcOffsetMinutes";
    private string? _json;

    internal object Project(object message)
    {
        if (_json is null) return message;
        var row = JsonSerializer.SerializeToNode(message)!.AsObject();
        row[Field] = JsonNode.Parse(_json);
        return row;
    }

    internal async Task Verify(Func<Task<JsonElement>> read, string textField, string text)
    {
        (string? Json, int? Expected)[] cases =
        [
            (null, null), ("-840", -840), ("840", 840), ("0", 0), ("345", 345), ("-225", -225),
            ("855", null), ("-855", null), ("2147483648", null), ("31", null), ("-1", null),
            ("15.5", null), ("15.0", null), ("\"15\"", null), ("true", null), ("{}", null),
            ("[]", null), ("null", null)
        ];
        try
        {
            foreach (var (json, expected) in cases)
            {
                _json = json;
                var row = (await read()).GetProperty("messages").EnumerateArray().Single();
                var present = row.TryGetProperty(Field, out var value);
                if (row.GetProperty(textField).GetString() != text || present != expected.HasValue ||
                    (present && value.GetInt32() != expected))
                    throw new InvalidOperationException($"Unexpected {textField} projection for {Field}={json ?? "absent"}");
            }
        }
        finally { _json = null; }
    }
}
