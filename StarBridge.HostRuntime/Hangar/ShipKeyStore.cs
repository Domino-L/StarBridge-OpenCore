using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>
/// Keeps the Hong Kong ship key for each account in one file, replaced atomically.
/// The local hangar file already holds the pledge numbers, so this adds no new exposure on this computer.
/// </summary>
internal sealed class ShipKeyStore(string root)
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    { UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow };
    private readonly object _gate = new();
    private readonly string _directory = Path.Combine(root, "hangar-ship-key-hk-v1");

    private sealed record Record([property: JsonRequired] int SchemaVersion, [property: JsonRequired] string Key);

    internal ShipKeySecret? Read(BridgeAccountContext owner) => ReadRecord(owner) is { } record ? Secret(record) : null;

    /// <summary>Stores a fetched secret. A different secret for the same account (account migration) replaces it.</summary>
    internal ShipKeySecret Save(BridgeAccountContext owner, ShipKeySecret secret)
    {
        lock (_gate)
        {
            var current = ReadRecord(owner);
            if (current is not null && Secret(current).Fingerprint == secret.Fingerprint) return secret;
            Write(owner, new(1, Convert.ToBase64String(secret.Key)));
            return secret;
        }
    }

    private static ShipKeySecret Secret(Record record) => new(Convert.FromBase64String(record.Key));

    private string PathFor(BridgeAccountContext owner) => Path.Combine(_directory, Convert.ToHexString(SHA256.HashData(
        Encoding.UTF8.GetBytes(JsonSerializer.Serialize(new[] { owner.Environment, owner.Authority, owner.Subject })))).ToLowerInvariant() + ".json");

    private Record? ReadRecord(BridgeAccountContext owner)
    {
        var path = PathFor(owner);
        if (!File.Exists(path)) return null;
        try
        {
            var record = JsonSerializer.Deserialize<Record>(File.ReadAllBytes(path), Json);
            if (record is not { SchemaVersion: 1 } || Convert.FromBase64String(record.Key).Length != 32)
                return null;
            return record;
        }
        // An unreadable copy is fetched again from SCM; it is never guessed or regenerated here.
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or FormatException)
        { return null; }
    }

    private void Write(BridgeAccountContext owner, Record record)
    {
        Directory.CreateDirectory(_directory);
        var path = PathFor(owner);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllBytes(temporary, JsonSerializer.SerializeToUtf8Bytes(record, Json));
            if (File.Exists(path)) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }
}
