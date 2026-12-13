using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    private sealed record OfficialInventoryObservation(string State, HashSet<(string Id, string Code)>? Ships = null);
    private sealed record OfficialInventoryCache(string Scope, DateTimeOffset Expires, OfficialInventoryObservation Value);
    private readonly SemaphoreSlim _officialInventoryRead = new(1);
    private OfficialInventoryCache? _officialInventoryCache;

    internal void InvalidateOfficialInventory(string scope)
    {
        lock (_officialHangarGate)
            if (_officialInventoryCache?.Scope == scope) _officialInventoryCache = null;
    }

    internal object RecheckOfficialInventory(JsonElement body, string scope, Action current, Func<LocalHangarSnapshot> local)
    {
        Validate(body, "inventoryEditRef");
        var reference = Text(body, "inventoryEditRef", 32);
        current();
        if (!_officialHangarEdits.TryGetValue(reference, out var edit) || edit.AccountScope != scope ||
            edit.Expires <= _targetClock.GetUtcNow())
            return new { schemaVersion = 1, serverInventory = "unknown" };
        var state = "notApplicable";
        if (edit.CanGrant && edit.Revision is not null && edit.Strategy == "organizationPool")
        {
            state = "unknown";
            if (CachedOfficialInventory(scope, allowExpired: true) is { } cached)
            {
                try { state = CompareOfficialInventory(cached, CommunityHangarPublication.Build(local())); }
                catch (Exception error) when (error is LocalHangarStoreException or IOException or UnauthorizedAccessException) { }
            }
        }
        current();
        return new { schemaVersion = 1, serverInventory = state };
    }

    /// <summary>
    /// "Refresh" on an open editor: re-reads only the hangar snapshot (no cache) for the edit the editor
    /// already holds. It never repeats the sharing read, so nothing on the relay changes.
    /// </summary>
    internal async Task<object> RefreshOfficialInventoryAsync(string bearer, JsonElement body, string scope,
        Action current, Func<LocalHangarSnapshot> local, CancellationToken token)
    {
        Validate(body, "inventoryEditRef", "inventoryRefresh");
        var reference = Text(body, "inventoryEditRef", 32);
        current();
        if (!_officialHangarEdits.TryGetValue(reference, out var edit) || edit.AccountScope != scope ||
            edit.Expires <= _targetClock.GetUtcNow())
            return new { schemaVersion = 1, serverInventory = "unknown" };
        var state = "notApplicable";
        if (edit.CanGrant && edit.Revision is not null && edit.Strategy == "organizationPool")
        {
            LocalHangarSnapshot? snapshot = null;
            try { snapshot = local(); }
            catch (Exception error) when (error is LocalHangarStoreException or IOException or UnauthorizedAccessException) { }
            state = await ReadOfficialInventoryStatusAsync(bearer, scope, snapshot, refresh: true, current, token);
        }
        current();
        return new { schemaVersion = 1, serverInventory = state };
    }

    private OfficialInventoryObservation? CachedOfficialInventory(string scope, bool allowExpired = false)
    {
        lock (_officialHangarGate)
            return _officialInventoryCache is { } cached && cached.Scope == scope &&
                (allowExpired || cached.Expires > _targetClock.GetUtcNow()) ? cached.Value : null;
    }

    internal async Task<string> ReadOfficialInventoryStatusAsync(string bearer, string scope,
        LocalHangarSnapshot? local, bool refresh, Action current, CancellationToken token)
    {
        if (local is not { Revision: > 0, SavedAt: not null, Partial: false }) return "unknown";
        var projected = CommunityHangarPublication.Build(local);
        await _officialInventoryRead.WaitAsync(token);
        try
        {
            current();
            if (!refresh && CachedOfficialInventory(scope) is { } cached)
                return CompareOfficialInventory(cached, projected);
            var epoch = Interlocked.Read(ref _officialHangarEpoch);
            var value = await ReadOfficialInventoryAsync(bearer, token);
            current();
            lock (_officialHangarGate)
            {
                if (epoch != _officialHangarEpoch) return "unknown";
                _officialInventoryCache = new(scope, _targetClock.GetUtcNow().AddSeconds(60), value);
            }
            return CompareOfficialInventory(value, projected);
        }
        finally { _officialInventoryRead.Release(); }
    }

    /// <summary>What the account already has published on the relay (one list shared by both routes).</summary>
    /// <remarks><see cref="PublishedHangarBaseline.OwnPlain"/>: no image, and every published instance ID is one
    /// this computer is about to publish (same ship-key choice), so a full republish loses nothing.</remarks>
    internal enum PublishedHangarBaseline { Unknown, Empty, Plain, OwnPlain, WithImages }

    /// <summary>
    /// D98 R1 P1: a default write replaces the account's whole published list, so it must not run over a
    /// list someone already published (with or without custom images). Read-only; any failure is Unknown.
    /// </summary>
    internal async Task<PublishedHangarBaseline> ReadPublishedHangarBaselineAsync(string bearer, CancellationToken token,
        IReadOnlySet<string>? ownIds = null)
    {
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(4));
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, "/api/profile/me/hangar-snapshot"));
            request.Headers.Authorization = new("Bearer", bearer);
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if (response.StatusCode != HttpStatusCode.OK) return PublishedHangarBaseline.Unknown;
            var value = await ReadOfficialHangarJson(response, deadline.Token, 32 * 1024 * 1024);
            if (value.GetProperty("schemaVersion").GetInt32() != 1) return PublishedHangarBaseline.Unknown;
            // The relay answers "unavailable" when the account has no published inventory at all.
            var state = value.GetProperty("state").GetString();
            if (state == "unavailable") return PublishedHangarBaseline.Empty;
            if (state != "available") return PublishedHangarBaseline.Unknown;
            var ships = value.GetProperty("ships");
            if (ships.GetArrayLength() == 0) return PublishedHangarBaseline.Empty;
            var own = ownIds is not null;
            foreach (var ship in ships.EnumerateArray())
            {
                if (ship.GetProperty("fields").TryGetProperty("imageMediaId", out var image) &&
                    image.ValueKind == JsonValueKind.String && !string.IsNullOrEmpty(image.GetString()))
                    return PublishedHangarBaseline.WithImages;
                // An instance ID missing, or not in this computer's publication, means another device's ship.
                own = own && ship.TryGetProperty("instanceId", out var instance) && instance.ValueKind == JsonValueKind.String &&
                    instance.GetString() is { Length: > 0 } id && ownIds!.Contains(id);
            }
            return own ? PublishedHangarBaseline.OwnPlain : PublishedHangarBaseline.Plain;
        }
        catch (Exception error) when (!token.IsCancellationRequested &&
            error is HttpRequestException or IOException or OperationCanceledException or TimeoutException or
                UnauthorizedAccessException or JsonException or
                AccountBridgeHostException or InvalidOperationException or KeyNotFoundException or FormatException) { }
        return PublishedHangarBaseline.Unknown;
    }

    private static string CompareOfficialInventory(OfficialInventoryObservation remote, CommunityPublishedShip[] local) =>
        remote.Ships is null ? remote.State : remote.Ships.SetEquals(local.Select(ship => (ship.Id, ship.Code))) ? "synced" : "notSynced";

    private async Task<OfficialInventoryObservation> ReadOfficialInventoryAsync(string bearer, CancellationToken token)
    {
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(4));
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, "/api/profile/me/hangar-snapshot"));
            request.Headers.Authorization = new("Bearer", bearer);
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if (response.StatusCode == HttpStatusCode.OK)
                return ParseOfficialInventory(await ReadOfficialHangarJson(response, deadline.Token, 32 * 1024 * 1024));
        }
        catch (Exception error) when (!token.IsCancellationRequested &&
            error is HttpRequestException or IOException or OperationCanceledException or TimeoutException or
                UnauthorizedAccessException or JsonException or
                AccountBridgeHostException or InvalidOperationException or KeyNotFoundException or FormatException) { }
        try { ReadDiagnostic?.Invoke("official-hangar-inventory", "unavailable", null, 0); }
        catch { /* The optional indicator survives diagnostic failures. */ }
        return new("unknown");
    }

    private static OfficialInventoryObservation ParseOfficialInventory(JsonElement value)
    {
        if (value.GetProperty("schemaVersion").GetInt32() != 1) return new("unknown");
        var state = value.GetProperty("state").GetString();
        if (state is "unavailable" or "ambiguous" or "needs-review") return new("notSynced");
        if (state != "available") return new("unknown");
        var ships = value.GetProperty("ships");
        if (ships.GetArrayLength() > OfficialHangarMaximumSelected) return new("notSynced");
        var ids = new HashSet<string>(StringComparer.Ordinal);
        var result = new HashSet<(string, string)>();
        foreach (var ship in ships.EnumerateArray())
        {
            if (!ship.TryGetProperty("instanceId", out var instance) || instance.ValueKind != JsonValueKind.String)
                return new("notSynced");
            var id = instance.GetString();
            // The integrated relay serializes MigrationShip.Fields as "fields".
            var code = ship.GetProperty("fields").GetProperty("code").GetString();
            if (id is not { Length: > 0 and <= 128 } || id != id.Trim() || id.Any(char.IsControl) ||
                !ids.Add(id) || string.IsNullOrWhiteSpace(code)) return new("notSynced");
            result.Add((id, code));
        }
        return new("available", result);
    }
}
