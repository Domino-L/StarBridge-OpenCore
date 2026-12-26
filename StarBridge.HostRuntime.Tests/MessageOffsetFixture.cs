using System.Text.Json;
using System.Text.Json.Nodes;

// Vary only the optional field in the local Java response. Check the projected
// bridge row, including omission on old servers and on malformed values.
internal sealed class MessageOffsetFixture
{
    private const string Field = "senderUtcOffsetMinutes";
    private string? _json;
    private string _retracted = "";

    // Core keeps the row of a retracted message and blanks its text, trade card and reply data.
    internal object[] Page(IEnumerable<object> messages)
    {
        var rows = messages.Select(Project).ToArray();
        if (_retracted == "") return rows;
        return _retracted.Select((kind, index) =>
        {
            var row = JsonSerializer.SerializeToNode(rows[0])!.AsObject();
            row["id"] = 9000 + index;
            row["sequence"] = 1 + index;
            row["clientMessageId"] = "retract-" + index;
            row["retracted"] = kind == 'r';
            if (kind != 'r') return (object)row;
            row["body"] = null;
            row["retractedAt"] = "2026-01-01T00:00:00Z";
            if (row.ContainsKey("tradeContext")) row["tradeContext"] = null;
            return row;
        }).ToArray();
    }

    internal long Latest(long actual) => _retracted == "" ? actual : _retracted.Length;

    // Alone, a whole page, first, last and between ordinary messages.
    internal async Task VerifyRetracted(Func<Task<JsonElement>> read, string textField, string text,
        Func<JsonElement, bool> marked)
    {
        try
        {
            foreach (var page in new[] { "r", "rrr", "rtt", "ttr", "trt" })
            {
                _retracted = page;
                var rows = (await read()).GetProperty("messages").EnumerateArray().ToArray();
                if (rows.Length != page.Length || rows.Select((row, index) => page[index] == 'r'
                    ? marked(row) && row.GetProperty(textField).GetString() == ""
                    : !marked(row) && row.GetProperty(textField).GetString() == text).Contains(false))
                    throw new InvalidOperationException($"A page with retracted messages must stay readable ({textField}, {page})");
            }
        }
        finally { _retracted = ""; }
    }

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
