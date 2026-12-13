using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.ShipMedia;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>
/// The images this computer last shared with organizations, per account: local ship ID to relay media ID. Older relays
/// rebuild the published hangar from each publication, so a publication without image IDs (the automatic one after an
/// RSI read, or a save with "上传新图片" unticked) used to turn every shared image back into the catalog image. Those
/// publications now carry the remembered IDs again. One small file per account, replaced atomically.
/// </summary>
internal sealed class HangarSharedImageStore(string root)
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    { UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow };
    private readonly object _gate = new();
    private readonly string _directory = Path.Combine(root, "hangar-shared-images-v1");

    private sealed record Record([property: JsonRequired] int SchemaVersion, [property: JsonRequired] Dictionary<string, string> Images);

    internal IReadOnlyDictionary<string, string> Read(BridgeAccountContext owner)
    {
        var path = PathFor(owner);
        if (!File.Exists(path)) return new Dictionary<string, string>(StringComparer.Ordinal);
        try
        {
            var record = JsonSerializer.Deserialize<Record>(File.ReadAllBytes(path), Json);
            if (record is not { SchemaVersion: 1, Images: { } images } || images.Count > 20000 ||
                images.Any(pair => pair.Key is not { Length: > 0 and <= 128 } || pair.Value is not { Length: > 0 and <= 128 }))
                return new Dictionary<string, string>(StringComparer.Ordinal);
            return new Dictionary<string, string>(images, StringComparer.Ordinal);
        }
        // An unreadable copy only means nothing is carried; the next save with images records again.
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
        { return new Dictionary<string, string>(StringComparer.Ordinal); }
    }

    internal void Write(BridgeAccountContext owner, IReadOnlyDictionary<string, string> images)
    {
        lock (_gate)
        {
            var path = PathFor(owner);
            if (images.Count == 0) { if (File.Exists(path)) File.Delete(path); return; }
            Directory.CreateDirectory(_directory);
            var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                File.WriteAllBytes(temporary, JsonSerializer.SerializeToUtf8Bytes(
                    new Record(1, new Dictionary<string, string>(images, StringComparer.Ordinal)), Json));
                if (File.Exists(path)) File.Replace(temporary, path, null);
                else File.Move(temporary, path);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
        }
    }

    /// <summary>A ship set to "只用图鉴图" forgets its shared image: switching back never re-attaches it by itself.</summary>
    internal void Forget(BridgeAccountContext owner, string localShipId)
    {
        lock (_gate)
        {
            var images = Read(owner);
            if (!images.ContainsKey(localShipId)) return;
            Write(owner, images.Where(pair => pair.Key != localShipId).ToDictionary(pair => pair.Key, pair => pair.Value, StringComparer.Ordinal));
        }
    }

    private string PathFor(BridgeAccountContext owner) => Path.Combine(_directory, Convert.ToHexString(SHA256.HashData(
        Encoding.UTF8.GetBytes(JsonSerializer.Serialize(new[] { owner.Environment, owner.Authority, owner.Subject })))).ToLowerInvariant() + ".json");
}

/// <summary>Which remembered images a publication carries, and what to remember after a save with images.</summary>
internal static class HangarSharedImageCarry
{
    /// <summary>
    /// Puts each remembered image back on its ship when it is still this owner's image, bound to the ship's published
    /// instance ID (the stable key once rebound) for the same model. Catalog-only ships never carry one. Returns the
    /// publication and the entries still valid; the others (catalog-only, image gone, ship gone) are to be forgotten.
    /// </summary>
    internal static (CommunityPublishedShip[] Ships, Dictionary<string, string> Valid, bool Attached) Attach(
        CommunityPublishedShip[] ships, LocalHangarSnapshot local, ShipKeyGate.Choice choice,
        IReadOnlyDictionary<string, string> remembered, IReadOnlyCollection<ShipMediaSummaryContract> mine, string owner)
    {
        var valid = new Dictionary<string, string>(StringComparer.Ordinal);
        if (remembered.Count == 0) return (ships, valid, false);
        var catalog = LocalHangarStore.CatalogImageIds(local).ToHashSet(StringComparer.Ordinal);
        var attached = false;
        var result = ships.Select(ship =>
        {
            if (ShipKeyGate.LocalId(choice, local, ship.Id) is not { } localId || catalog.Contains(localId) ||
                !remembered.TryGetValue(localId, out var mediaId)) return ship;
            var media = mine.FirstOrDefault(row => row.MediaId == mediaId);
            if (media is null || media.OwnerAccountId != owner || media.ShipInstanceId != ship.Id ||
                !string.Equals(media.ShipCode, ship.Code, StringComparison.OrdinalIgnoreCase)) return ship;
            valid[localId] = mediaId;
            if (ship.ImageMediaId is not null) return ship;
            attached = true;
            return ship with { ImageMediaId = mediaId };
        }).ToArray();
        return (result, valid, attached);
    }

    /// <summary>After a save that uploaded images: exactly the images this publication carried (catalog-only excluded).</summary>
    internal static Dictionary<string, string> Record(CommunityPublishedShip[] published, LocalHangarSnapshot local, ShipKeyGate.Choice choice)
    {
        var catalog = LocalHangarStore.CatalogImageIds(local).ToHashSet(StringComparer.Ordinal);
        var images = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var ship in published)
            if (ship.ImageMediaId is { } mediaId && ShipKeyGate.LocalId(choice, local, ship.Id) is { } localId && !catalog.Contains(localId))
                images[localId] = mediaId;
        return images;
    }

    internal static CommunityPublishedShip[] WithoutImages(CommunityPublishedShip[] ships) =>
        ships.Select(ship => ship.ImageMediaId is null ? ship : ship with { ImageMediaId = null }).ToArray();
}
