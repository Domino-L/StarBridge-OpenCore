using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private LocalPrivacyStore? _rallyPrivacy;
    private Func<BridgeAccountContext, long, PublicationVisibilitySnapshot, bool>? _rallyPublicationAllowed;
    private readonly object _rallyProjectionGate = new();
    private (long Generation, string Source, string Rally)? _rallyTarget;

    internal void ConfigureRallyPrivacy(LocalPrivacyStore store,
        Func<BridgeAccountContext, long, PublicationVisibilitySnapshot, bool> publicationAllowed)
    {
        _rallyPrivacy = store;
        _rallyPublicationAllowed = publicationAllowed;
    }

    internal bool CanReportRallyOnline(BridgeAccountContext owner, long generation, string source)
    {
        if (_publicationVisibility?.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false) is not
            { Mode: PlayerPresenceVisibilityMode.Online or PlayerPresenceVisibilityMode.InGame, SuspensionError: null } visibility ||
            _rallyPublicationAllowed?.Invoke(owner, generation, visibility) != true) return false;
        try
        {
            var settings = _rallyPrivacy?.Read(owner).Settings;
            return settings is { PublicationEnabled: true, OfficialFleet: { } choice } &&
                (choice.Fields & PlayerSharedStateFields.Presence) != 0 &&
                source == FormattableString.Invariant($"officialFleet:{choice.Target.OrganizationId}");
        }
        catch (LocalPrivacyException) { return false; }
    }

    public async Task<object> OfficialFleetRallyAsync(BridgeAccountContext context, JsonElement body, CancellationToken token)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        _ = RequireSession(context);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            deadline.Token.ThrowIfCancellationRequested();
            if (_disposed || Generation != generation) throw new BridgeStaleGenerationException(generation, Generation);
            _ = RequireSession(context);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var source = body.ValueKind == JsonValueKind.Object && body.TryGetProperty("sourceRef", out var sourceValue) &&
            sourceValue.ValueKind == JsonValueKind.String ? sourceValue.GetString() ?? "" : "";
        var reported = false;
        bool CanReport() => reported = CanReportRallyOnline(context, generation, source);
        Current();
        var result = await SendRelayRequestAsync<object>(session, (active, ct) =>
            client.OfficialRallyAsync(active.AccessToken, body, Current, ct, CanReport, _rallyPrivacy?.PositiveAdmission), deadline.Token);
        Current();
        CommitSharingSession(session, result.ActiveSession);
        Current();
        RecordRally(context, generation, body);
        var action = body.GetProperty("action").GetString();
        if (action == "eligibility") return result.Result;
        var projection = (JsonElement)result.Result;
        var viewerOnline = CanReportRallyOnline(context, generation, source) &&
            (action != "read" || body.GetProperty("online").GetBoolean() && reported);
        Current();
        return ProjectRallyForViewer(projection, generation, source, action!, reported, viewerOnline);
    }

    internal JsonElement ProjectRallyForViewer(JsonElement projection, long generation, string source, string action,
        bool reported, bool viewerOnline)
    {
        var local = JsonNode.Parse(projection.GetRawText())!.AsObject();
        local["viewerOnline"] = viewerOnline;
        if (local["rally"] is not JsonObject rally || rally["state"]?.GetValue<string>() != "active")
            return JsonSerializer.SerializeToElement(local);
        var key = (generation, source, rally["rallyId"]!.GetValue<string>());
        var answer = rally["response"]?.GetValue<string>();
        var isStarter = rally["starter"]?["isSelf"]?.GetValue<bool>();
        lock (_rallyProjectionGate)
        {
            if (action == "read" && reported && isStarter == false) _rallyTarget = key;
            // Relay onlineCount already excludes the viewer. A confirmed target
            // can still be present in its pending/answer totals after online=0.
            if (!viewerOnline && isStarter != true)
            {
                var bucket = answer ?? (_rallyTarget == key ? "pending" : null);
                if (bucket is not null) rally[bucket] = Math.Max(0, rally[bucket]!.GetValue<int>() - 1);
                else if (rally["pending"]!.GetValue<int>() > 0) rally["pending"] = null;
            }
        }
        return JsonSerializer.SerializeToElement(local);
    }
}
