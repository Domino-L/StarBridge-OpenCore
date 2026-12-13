using System.Text.Json;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Privacy;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    internal enum HangarDefaultResult { Retry, Existing, Applied }
    private sealed record CommunityHangarDefaultDraft(bool HasChoice, string? EditRef, string[] Refs);
    private sealed record OfficialHangarDefaultDraft(OfficialHangarTarget? Target, bool HasChoice, string? EditRef, string[] Refs);
    private static JsonElement HangarDefaultRead => JsonSerializer.SerializeToElement(new { schemaVersion = 1 });

    // Membership epoch is intentionally absent. A prior membership's choice is
    // returned by /intents even when the current view says selectionRequired.
    private static bool SameOfficialOrganization(OfficialHangarTarget left, OfficialHangarTarget right) =>
        left.AuthorityNamespace == right.AuthorityNamespace && left.OrganizationId == right.OrganizationId;

    // D98 R1 P1: both routes publish into one per-account list on the relay. Before replacing it, the
    // caller's guard decides from what is already published (null = go ahead).
    // The set this computer would publish uses the same ship-key choice as the save that follows.
    private async Task<HangarDefaultResult?> PublishedGuard(string bearer, Action current,
        Func<PublishedHangarBaseline, HangarDefaultResult?>? guard, Func<LocalHangarSnapshot> local, CancellationToken token)
    {
        if (guard is null) return null;
        HashSet<string>? ownIds = null;
        try { ownIds = CommunityHangarPublication.Build(local()).Select(ship => ship.Id).ToHashSet(StringComparer.Ordinal); }
        catch (Exception error) when (error is LocalHangarStoreException or IOException or UnauthorizedAccessException) { }
        current();
        var baseline = await ReadPublishedHangarBaselineAsync(bearer, token, ownIds);
        current();
        return guard(baseline);
    }

    internal async Task<HangarDefaultResult> InitializeCommunityHangarAsync(string bearer, string scope,
        Action current, Func<LocalHangarSnapshot> local, CancellationToken token, Func<CancellationToken, Task>? prepare = null,
        Func<PublishedHangarBaseline, HangarDefaultResult?>? publishedGuard = null)
    {
        var draft = (CommunityHangarDefaultDraft)await ReadHangarSharingAsync(bearer, HangarDefaultRead,
            scope, current, token, forDefault: true);
        if (draft.HasChoice) return HangarDefaultResult.Existing;
        if (draft.EditRef is null) return HangarDefaultResult.Retry;
        if (prepare is not null) await prepare(token);
        if (await PublishedGuard(bearer, current, publishedGuard, local, token) is { } stop) return stop;
        var body = JsonSerializer.SerializeToElement(new
        {
            schemaVersion = 1, editRef = draft.EditRef, selectedRefs = draft.Refs, inventoryMode = "local"
        });
        var result = await SaveHangarSharingAsync(bearer, body, scope, current, token,
            () => CommunityHangarPublication.Build(local()));
        if (result.Status == "accepted") return HangarDefaultResult.Applied;
        if (result.Error == "refreshRequired")
        {
            current();
            var saved = await ReadHangarConsent(bearer, token);
            current();
            if (saved.Explicit) return HangarDefaultResult.Existing;
        }
        return HangarDefaultResult.Retry;
    }

    internal async Task<(string? Organization, HangarDefaultResult Result)> InitializeOfficialHangarAsync(
        string bearer, string scope, Action current, Func<LocalHangarSnapshot> local,
        Func<string, bool> complete, CancellationToken token, Func<CancellationToken, Task>? prepare = null,
        Func<PublishedHangarBaseline, HangarDefaultResult?>? publishedGuard = null,
        Func<Action, PositivePublicationSend>? sharingGuard = null)
    {
        var draft = (OfficialHangarDefaultDraft)await ReadOfficialHangarSharingCore(bearer, HangarDefaultRead,
            scope, current, local, token, negotiateImages: false, inventoryReady: false,
            defaults: new(target => complete(OfficialOrganization(target)), prepare));
        if (draft.Target is not { } target) return (null, HangarDefaultResult.Retry);
        var organization = OfficialOrganization(target);
        if (draft.HasChoice) return (organization, HangarDefaultResult.Existing);
        if (draft.EditRef is null) return (organization, HangarDefaultResult.Retry);
        if (await PublishedGuard(bearer, current, publishedGuard, local, token) is { } stop) return (organization, stop);
        var body = JsonSerializer.SerializeToElement(new
        {
            schemaVersion = 1, editRef = draft.EditRef, sourceRef = target.SourceRef,
            strategy = "organizationPool", selectedRefs = draft.Refs
        });
        var result = await SaveOfficialHangarSharingAsync(bearer, body, scope, current, local, token, sharingGuard);
        if (result.Status == "accepted") return (organization, HangarDefaultResult.Applied);
        if (result.Error == "refreshRequired")
        {
            current();
            var intents = await ReadOfficialHangarIntents(bearer, token);
            current();
            if (intents.Any(intent => SameOfficialOrganization(intent.Target, target)))
                return (organization, HangarDefaultResult.Existing);
        }
        return (organization, HangarDefaultResult.Retry);
    }

    private static string OfficialOrganization(OfficialHangarTarget target) =>
        target.AuthorityNamespace + "\n" + target.SourceRef;
}
