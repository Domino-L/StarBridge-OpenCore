using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Support;

internal static class BlueprintPage
{
    private const int MaxRows = 4096;
    private const int Budget = BridgeProtocol.MaximumFrameBytes - 64 * 1024;
    private const int CursorLength = 8 + 64;

    internal static void ValidateLimit(JsonElement body)
    {
        if (body.TryGetProperty("limit", out var value) &&
            (!value.TryGetInt32(out var limit) || limit is < 1 or > MaxRows))
            throw new ArgumentException("Invalid page limit.");
    }

    internal static BridgeDispatchBatch Read(BridgeEnvelope request, BlueprintSnapshot snapshot, string? reason)
    {
        var rows = snapshot.Records;
        var body = request.Payload;
        var limit = body.TryGetProperty("limit", out var value) ? value.GetInt32() : MaxRows;
        byte[]? digest = null;
        string Cursor(int index)
        {
            digest ??= Digest(rows);
            var position = index.ToString("X8", CultureInfo.InvariantCulture);
            return position + Convert.ToHexString(SHA256.HashData(
                JsonSerializer.SerializeToUtf8Bytes(new { position, digest })));
        }

        var start = 0;
        if (body.TryGetProperty("cursor", out var field))
        {
            if (field.ValueKind != JsonValueKind.String || field.GetString() is not { Length: CursorLength } cursor ||
                !int.TryParse(cursor.AsSpan(0, 8), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out start) ||
                start <= 0 || start >= rows.Length || cursor != Cursor(start))
                return BlueprintRecordsRuntime.Error(request, "invalidCursor");
        }

        BridgeEnvelope Response(BlueprintRow[] records, string? nextCursor) => BridgeEnvelope.Response(request, new
        {
            schemaVersion = 1, records, total = rows.Length, nextCursor, imported = snapshot.Imported, partial = true,
            importAvailable = reason is null, importUnavailableReason = reason
        });

        // Compact Bridge JSON: reserve the entire envelope with an empty array and a full hex cursor.
        // Each row adds its encoded bytes and, after the first, one comma.
        var options = BridgeProtocol.JsonOptions;
        var bytes = JsonSerializer.SerializeToUtf8Bytes(Response([], new string('0', CursorLength)), options).Length;
        var end = start;
        while (end < rows.Length && end - start < limit)
        {
            bytes += JsonSerializer.SerializeToUtf8Bytes(rows[end], options).Length + (end == start ? 0 : 1);
            if (bytes > Budget) break;
            end++;
        }
        if (end == start && start < rows.Length)
            return BlueprintRecordsRuntime.Error(request, "storageUnavailable");
        return new(Response(rows[start..end], end < rows.Length ? Cursor(end) : null), []);
    }

    private static byte[] Digest(BlueprintRow[] rows)
    {
        using var hash = SHA256.Create();
        using var stream = new CryptoStream(Stream.Null, hash, CryptoStreamMode.Write);
        JsonSerializer.Serialize(stream, rows, BridgeProtocol.JsonOptions);
        stream.FlushFinalBlock();
        return hash.Hash!;
    }
}
