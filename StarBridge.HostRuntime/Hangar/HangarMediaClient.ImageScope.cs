namespace StarBridge.HostRuntime.Hangar;

internal sealed partial class HangarMediaClient
{
    internal async Task DeleteRestrictedMediaAsync(string bearer, string owner, string[] instanceIds,
        Action current, CancellationToken token)
    {
        var deleteIds = instanceIds.ToHashSet(StringComparer.Ordinal);
        var media = await ReadAsync(bearer, owner, current, token);
        foreach (var row in media.Where(row => deleteIds.Contains(row.ShipInstanceId)))
            await DeleteAsync(bearer, row.MediaId, current, token);
    }
}
