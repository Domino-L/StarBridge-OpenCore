using System.Security.Cryptography;
using System.Text;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>
/// The account's ship key secret, issued by SCM (<c>GET /app-api/starbridge/v1/ship-key</c>). Every computer of
/// the account gets the same secret, so the same RSI ship gets the same published instance ID on each of them.
/// </summary>
internal sealed class ShipKeySecret
{
    internal ShipKeySecret(byte[] key)
    {
        if (key is not { Length: 32 }) throw new ArgumentException("A ship key secret is 32 bytes.", nameof(key));
        Key = key.ToArray();
        Fingerprint = Convert.ToHexString(SHA256.HashData(Key))[..16].ToLowerInvariant();
    }

    internal byte[] Key { get; }

    /// <summary>Identifies the key for local cache comparisons.</summary>
    internal string Fingerprint { get; }

    internal ShipKeyMap Map(LocalHangarSnapshot snapshot) => ShipKeyMap.Create(this, snapshot);
}

/// <summary>
/// Local ship ID to stable image-scope key for the current ships of one snapshot. The key is
/// HMAC-SHA256(secret, input) cut to 32 hex characters, the shape of a local ID. The input is built from the RSI pledge
/// number, which never leaves this computer:
/// <list type="bullet">
/// <item>a pledge with one current ship: the pledge number only, so an upgrade (CCU) that renames the ship keeps it;</item>
/// <item>a pledge with several: pledge number, title, liner and the n-th ship of that model in the pledge, counted in
/// this computer's saved order (added time, then local ID). Two computers that read the same pledge in another order
/// can swap the settings of two identical ships; nothing else.</item>
/// </list>
/// Former ships are never published and have no key.
/// </summary>
internal sealed class ShipKeyMap
{
    private readonly Dictionary<string, string> _toKey;
    private readonly Dictionary<string, string> _toLocal;

    private ShipKeyMap(Dictionary<string, string> toKey)
    {
        _toKey = toKey;
        _toLocal = new(StringComparer.Ordinal);
        foreach (var (local, key) in toKey)
            if (!_toLocal.TryAdd(key, local))
                throw new LocalHangarStoreException("hangar.ship_key_collision", "Two ships produced one stable key.");
    }

    internal IReadOnlyDictionary<string, string> LocalToKey => _toKey;

    internal bool TryKey(string localId, out string key) => _toKey.TryGetValue(localId, out key!);

    internal string? LocalId(string key) => _toLocal.GetValueOrDefault(key);

    internal static ShipKeyMap Create(ShipKeySecret secret, LocalHangarSnapshot snapshot)
    {
        var toKey = new Dictionary<string, string>(StringComparer.Ordinal);
        using var hmac = new HMACSHA256(secret.Key);
        string Key(string input) =>
            Convert.ToHexString(hmac.ComputeHash(Encoding.UTF8.GetBytes("sb-ship-v1|" + input)))[..32].ToLowerInvariant();
        foreach (var pledge in snapshot.Ships.GroupBy(ship => ship.PledgeKey, StringComparer.Ordinal))
        {
            var ships = pledge.ToArray();
            if (ships.Length == 1)
            {
                toKey[ships[0].Id] = Key("p|" + pledge.Key);
                continue;
            }
            foreach (var model in ships.GroupBy(ship => (Title: Normalize(ship.Title), Liner: Normalize(ship.Liner))))
            {
                var ordinal = 0;
                foreach (var ship in model.OrderBy(ship => ship.AddedAt).ThenBy(ship => ship.Id, StringComparer.Ordinal))
                    toKey[ship.Id] = Key($"m|{pledge.Key}|{model.Key.Title}|{model.Key.Liner}|{ordinal++}");
            }
        }
        return new(toKey);
    }

    private static string Normalize(string? text) =>
        string.Join(' ', (text ?? "").Normalize(NormalizationForm.FormC).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
            .ToLowerInvariant().Replace("|", "/");
}
