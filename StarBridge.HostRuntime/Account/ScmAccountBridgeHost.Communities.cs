using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    public async Task<VisitorPersonalProfileResult> ReadMemberPersonalProfileAsync(
        BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        if (session.Scm is not null && _communities is not null)
        {
            // Validate the original member-route shape and its scoped target before adapting to the shared reader.
            _communities.ResolveVisitorProfileTarget(payload, FriendScope(context, generation), null, allowHistoricalProfile: true);
            return await ReadUserProfileAsync(context, JsonSerializer.SerializeToElement(new {
                schemaVersion = 1, source = "community",
                reference = payload.GetProperty("memberRef").GetString(),
                contextRef = payload.GetProperty("targetRef").GetString()
            }), token);
        }
        if (session.Legacy is null || _legacyPasswordLogin is null || _communities is null)
            throw new AccountBridgeHostException("profile.visitor_unavailable");
        var target = _communities.ResolveVisitorProfileTarget(payload, FriendScope(context, generation), session.Legacy.AccountId);
        var result = await SendRelayRequestAsync(session,
            (active, ct) => _legacyPasswordLogin.ReadVisitorProfileAsync(active.Legacy!, target, ct), token);
        if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
        RequireSameRelaySession(session, RequireRelaySession(context));
        return new(result.Result);
    }

    public Task<object> PreviewCommunityInviteAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityInviteAsync(context, payload, false, token);
    public Task<object> AcceptCommunityInviteAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityInviteAsync(context, payload, true, token);
    private async Task<object> CommunityInviteAsync(BridgeAccountContext context, JsonElement payload, bool accept, CancellationToken token)
    {
        if (accept) CommunityClient.ParseInviteAcceptance(payload); else CommunityClient.ParseInvitePreview(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) => accept
            ? await client.AcceptInviteAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct)
            : await client.PreviewInviteAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct,
                wpfS2: active.Legacy is not null), token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }

    public Task<object> ReadCommunityWorkspaceAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ReadCommunitySurfaceAsync(context, payload, "workspace", token);
    public Task<object> ReadCommunityLogsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ReadCommunitySurfaceAsync(context, payload, "logs", token);
    public Task<object> ReadCommunityMediaAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ReadCommunitySurfaceAsync(context, payload, "media", token);
    public Task<object> ReadCommunityMemberAvatarsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ReadCommunitySurfaceAsync(context, payload, "memberAvatars", token);
    public Task<object> ReadCommunityProfileAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ReadCommunitySurfaceAsync(context, payload, "profile", token);
    public Task<object> ReadCommunityRolesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityRolesAsync(context, payload, false, token);
    public Task<object> ReadCommunityMemberRoleAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityMemberRoleAsync(context, payload, false, token);
    public Task<object> ReadCommunityMemberRemovalAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityMemberRemovalAsync(context, payload, false, token);
    public Task<object> RemoveCommunityMemberAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityMemberRemovalAsync(context, payload, true, token);
    private async Task<object> CommunityMemberRemovalAsync(BridgeAccountContext context, JsonElement payload, bool remove, CancellationToken token)
    {
        if (remove) CommunityClient.ValidateMemberRemoval(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) => active.Legacy is not null
            ? remove ? await client.WriteWpfS2GovernanceAsync(active.AccessToken, payload, FriendScope(context, generation), "remove", Current, ct)
                : await client.ReadWpfS2GovernanceAsync(active.AccessToken, payload, FriendScope(context, generation), "remove", Current, ct)
            : remove
            ? await client.RemoveMemberAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct)
            : await client.ReadMemberRemovalAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct), token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }
    public Task<object> SaveCommunityMemberRoleAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityMemberRoleAsync(context, payload, true, token);
    private async Task<object> CommunityMemberRoleAsync(BridgeAccountContext context, JsonElement payload, bool save, CancellationToken token)
    {
        if (save) CommunityClient.ValidateMemberRoleSave(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) => active.Legacy is not null
            ? save ? await client.WriteWpfS2GovernanceAsync(active.AccessToken, payload, FriendScope(context, generation), "role", Current, ct)
                : await client.ReadWpfS2GovernanceAsync(active.AccessToken, payload, FriendScope(context, generation), "role", Current, ct)
            : save
            ? await client.SaveMemberRoleAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct)
            : await client.ReadMemberRoleAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct), token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }
    public Task<object> SaveCommunityRolesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityRolesAsync(context, payload, true, token);
    private async Task<object> CommunityRolesAsync(BridgeAccountContext context, JsonElement payload, bool save, CancellationToken token)
    {
        if (save) CommunityClient.ValidateRolesSave(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) => active.Legacy is not null
            ? save ? await client.WriteWpfS2GovernanceAsync(active.AccessToken, payload, FriendScope(context, generation), "roles", Current, ct)
                : await client.ReadWpfS2GovernanceAsync(active.AccessToken, payload, FriendScope(context, generation), "roles", Current, ct)
            : save
            ? await client.SaveRolesAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct)
            : await client.ReadRolesAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct), token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }
    public async Task<object> ReadCommunityAdmissionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
        => await CommunityAdmissionsAsync(context, payload, false, token);
    public async Task<object> ManageCommunityAdmissionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
        => await CommunityAdmissionsAsync(context, payload, true, token);
    private async Task<object> CommunityAdmissionsAsync(BridgeAccountContext context, JsonElement payload, bool manage, CancellationToken token)
    {
        if (manage) CommunityClient.ParseAdmissionIntent(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) => manage
            ? await client.ManageAdmissionsAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct,
                wpfS2: active.Legacy is not null)
            : await client.ReadAdmissionsAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct,
                wpfS2: active.Legacy is not null), token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }
    private async Task<object> ReadCommunitySurfaceAsync(BridgeAccountContext context, JsonElement payload, string surface, CancellationToken token,
        bool backgroundActivity = false, bool includeManagement = true,
        Action<Overlay.InformationOverlayCommunityContent>? rosterReady = null)
    {
        var session = RequireRelaySession(context);
        var generation = Generation;
        var sequence = Interlocked.Increment(ref _playerActivitySequence);
        var rosterSequence = Interlocked.Increment(ref _workspaceRosterSequence);
        var rosterStartedAt = DateTimeOffset.UtcNow;
        Overlay.InformationOverlayCommunityContent? workspaceRoster = null;
        Notifications.PlayerActivitySourceSnapshot? activity = null;
        Action<Notifications.PlayerActivitySourceSnapshot>? observed = ObservePlayerActivity() ? value =>
        { if (backgroundActivity) PublishPlayerActivity(context, generation, sequence, value); else activity = value; } : null;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        RelayServicePolicy.Current.Require(Updates.RelayFeature.Organizations);
        var imageRead = surface == "media" && payload.ValueKind == JsonValueKind.Object &&
            payload.TryGetProperty("kind", out var imageKind) && imageKind.ValueKind == JsonValueKind.String && imageKind.GetString() == "logo"
                ? OrganizationImageReadStarting?.Invoke(context, generation, token) : null;
        Overlay.OverlayCommunityTarget? rosterTarget = null;
        if (surface == "workspace" && !backgroundActivity && payload.ValueKind == JsonValueKind.Object &&
            payload.TryGetProperty("targetRef", out var rosterReference) && rosterReference.ValueKind == JsonValueKind.String)
        {
            try { rosterTarget = client.OverlayTarget(rosterReference.GetString()!, FriendScope(context, generation)); }
            catch (AccountBridgeHostException) { } // The normal reader owns request validation/errors.
        }
        try
        {
            var identity = session.Scm?.AuthoritativeGameIdentity;
            var selfHandle = identity is not null &&
                Core.Identity.IdentityBindingPolicy.Evaluate(identity, (string?)null).State == Core.Identity.IdentityVerificationState.Verified
                ? identity.Handle : null;
            var rosterHandles = rosterTarget is null ? null :
                await ReadCommunityRosterHandleCasesAsync(context, generation, rosterTarget.Code, token);
            var result = await SendRelayRequestAsync(session,
                (active, ct) => surface switch
                {
                    "media" => client.ReadMediaAsync(active.AccessToken, payload, FriendScope(context, generation), ct),
                    "memberAvatars" => client.ReadMemberAvatarsAsync(active.AccessToken, payload, FriendScope(context, generation), ct),
                    "logs" => active.Legacy is not null
                        ? client.ReadWpfS2LogsAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct)
                        : client.ReadLogsAsync(active.AccessToken, payload, FriendScope(context, generation), ct),
                    "profile" => active.Legacy is { } legacy
                        ? client.ReadWpfS2ProfileAsync(active.AccessToken, payload, FriendScope(context, generation),
                            legacy.AccountId, ct)
                        : client.ReadProfileAsync(active.AccessToken, payload, FriendScope(context, generation), ct),
                    _ => client.ReadWorkspaceAsync(active.AccessToken, payload, FriendScope(context, generation), ct, observed, backgroundActivity,
                        !backgroundActivity || rosterReady is not null ? value => workspaceRoster = value : null,
                        includeManagement, selfHandle, rosterHandles)
                }, token);
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
            CommitSharingSession(session, result.ActiveSession);
            token.ThrowIfCancellationRequested();
            if (workspaceRoster is not null)
            {
                if (!backgroundActivity) CommunityRosterObserved?.Invoke(context, generation, rosterSequence, rosterStartedAt, workspaceRoster);
                rosterReady?.Invoke(workspaceRoster);
            }
            PublishPlayerActivity(context, generation, sequence, activity);
            if (surface == "media") ObserveOrganizationLogo(imageRead, context, generation, payload, result.Result, token);
            return result.Result;
        }
        catch (AccountBridgeHostException error) when (rosterTarget is not null &&
            error.Code is "communities.notAllowed" or "communities.notFound" or "communities.identityUnavailable")
        {
            if (!_disposed && generation == Generation && context == GameplayTimeContext)
                CommunityRosterRevoked?.Invoke(context, generation, rosterSequence, rosterTarget.Code);
            throw;
        }
    }

    public Task<object> GetCommunityCreationOptionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        RequireRelaySession(context);
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        return Task.FromResult(CommunityClient.CreationOptions(payload));
    }

    public async Task<object> SaveCommunityProfileAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        CommunityClient.ValidateProfileSave(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync(session,
            (active, ct) => active.Legacy is { } legacy
                ? client.SaveWpfS2ProfileAsync(active.AccessToken, payload, FriendScope(context, generation),
                    legacy.AccountId, Current, ct)
                : client.SaveProfileAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct), token);
        Current();
        _session = result.ActiveSession.Scm;
        if (result.Result is { Status: "accepted", OrganizationCode: { } code, OrganizationName: { } name })
            CommunityNameChanged?.Invoke(context, generation, code, name);
        return result.Result;
    }

    internal Action<BridgeAccountContext, long, string, string>? CommunityNameChanged { get; set; }

    public async Task<object> CreateCommunityAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        CommunityClient.ParseCreation(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync(session, (active, ct) =>
        {
            if (active.Legacy is not { } legacy)
                return client.CreateAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct);
            var gameName = _legacyIdentity?.Status == StarBridge.Core.Identity.ScmGameIdentityStatus.Verified
                ? _legacyIdentity.Handle?.Trim()
                : null;
            if (string.IsNullOrWhiteSpace(gameName))
                throw new AccountBridgeHostException("communities.identityRequired");
            var callsign = _legacyDisplayName?.Trim();
            var commander = string.IsNullOrWhiteSpace(callsign) ||
                            callsign.Equals(gameName, StringComparison.OrdinalIgnoreCase)
                ? gameName
                : $"{callsign} ({gameName})";
            return client.CreateWpfS2Async(active.AccessToken, payload, FriendScope(context, generation),
                legacy.AccountId, commander, Current, ct);
        }, token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }

    internal string? ExistingSidebarOrganizationRef(BridgeAccountContext context, long generation, string code) =>
        _communities?.ExistingOrganizationRef(FriendScope(context, generation), code);

    public Task<object> ReadCommunitiesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ReadCommunitiesCoreAsync(context, payload, token);

    private async Task<object> ReadCommunitiesCoreAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token,
        bool backgroundActivity = false, bool includeManagement = true)
    {
        var query = CommunityClient.ParseQuery(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        var rosterSequence = Interlocked.Increment(ref _workspaceRosterSequence);
        var rosterStartedAt = DateTimeOffset.UtcNow;
        IReadOnlyList<Overlay.InformationOverlayCommunityContent>? directoryRosters = null;
        var sequence = Interlocked.Increment(ref _playerActivitySequence);
        Notifications.PlayerActivitySourceSnapshot? activity = null;
        Action<Notifications.PlayerActivitySourceSnapshot>? observed = ObservePlayerActivity() ? value =>
        { if (backgroundActivity) PublishPlayerActivity(context, generation, sequence, value); else activity = value; } : null;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        RelayServicePolicy.Current.Require(Updates.RelayFeature.Organizations);
        var displayRead = await BeginOrganizationDisplayRead(context, generation, query, token);
        var withdrawDisplay = false;
        try
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
            var result = await SendRelayRequestAsync(session,
                (active, ct) => active.Legacy is { } legacy
                    ? client.ReadWpfS2Async(active.AccessToken, query, FriendScope(context, generation), legacy.AccountId, ct, observed, backgroundActivity, includeManagement,
                        !backgroundActivity && CommunityDirectoryObserved is not null ? value => directoryRosters = value : null)
                    : client.ReadAsync(active.AccessToken, query, FriendScope(context, generation), ct), token);
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
            CommitSharingSession(session, result.ActiveSession);
            token.ThrowIfCancellationRequested();
            if (directoryRosters is not null)
                CommunityDirectoryObserved?.Invoke(context, generation, rosterSequence, rosterStartedAt, directoryRosters);
            PublishPlayerActivity(context, generation, sequence, activity);
            ObserveOrganizationDisplay(displayRead, context, generation, query, result.Result, token);
            return result.Result;
        }
        catch (Exception error)
        {
            withdrawDisplay = error is not (OperationCanceledException or BridgeStaleGenerationException) &&
                error is not AccountBridgeHostException { Code: "communities.readTransient" } &&
                !(error is AccountBridgeHostException refusal && RelayServicePolicy.IsUnavailable(refusal.Code));
            throw;
        }
        finally
        {
            if (displayRead is not null) OrganizationReadFinished?.Invoke(displayRead, generation, withdrawDisplay);
        }
    }

    public async Task<object> ExecuteCommunityAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        CommunityClient.ParseCommand(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var result = await SendRelayRequestAsync(session,
            (active, ct) => client.ExecuteAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct), token);
        Current();
        _session = result.ActiveSession.Scm;
        return result.Result;
    }
}
