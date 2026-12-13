using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private CommunityNotificationRuntime? _communityNotifications;
    private readonly object _sidebarPolicyGate = new();
    private long _sidebarPolicyGeneration = -1;
    private Dictionary<string, bool> _sidebarMuteStates = new(StringComparer.Ordinal);
    internal (StarBridge.NativeBridge.BridgeAccountContext? Context, long Generation) NativeNotificationOwner => GameplayOwner();
    public IBridgeRequestDispatcher CreateNotificationPolicyDispatcher(NotificationSettingsBridgeDispatcher notifications) =>
        new NotificationPolicyBridgeDispatcher(notifications, this, () => _disposed ? (null, Generation) : GameplayOwner());
    public bool ConfigureCommunityNotifications(NotificationSettingsBridgeDispatcher notifications,
        NotificationAudioBridgeDispatcher? audio = null)
    {
        using var configuration = EnterAccountBusinessConfiguration();
        if (configuration is null) return false;
        if (_communityNotifications != null) throw new InvalidOperationException("Organization notifications already configured.");
        if (_host is not ICommunityNotificationReader reader) return false;
        _communityNotifications = new(reader, () => _disposed ? (null, Generation) : GameplayOwner(), async (notice, token) => {
            if (!token.IsCancellationRequested) audio?.TryPlayCommunity(notice);
            await notifications.PresentCommunityAsync(notice, token);
        }, pendingManagement: (generation, count) =>
            _dispatcher.PublishDomainEvent("notificationSettings.pendingManagement", generation,
                new { schemaVersion = 1, count }), announcements: notifications.CreateAnnouncementObserver(),
            sidebarPolicies: (context, generation, feed) => PublishSidebarPolicies(notifications, context, generation, feed));
        _communityNotifications.ObserveAccount();
        _host.AccountChanged += InvalidateCommunityNotifications;
        if (_host is Account.ScmAccountBridgeHost source) {
            source.NotificationMembershipChanged += InvalidateOrganizationNotifications;
            source.FleetMembershipObserved += ObserveNotificationOfficialMembership;
            source.CommunityDirectoryObserved += ConfirmNotificationCommunityDirectory;
            source.CommunityRosterRevoked += RevokeNotificationCommunity;
        }
        if (!_firstUseCandidate) _communityNotifications.Start();
        return true;
    }
    private void PublishSidebarPolicies(NotificationSettingsBridgeDispatcher notifications,
        BridgeAccountContext owner, long generation, CommunityNotificationFeed feed)
    {
        if (_disposed || _host is not Account.ScmAccountBridgeHost source || GameplayOwner() != (owner, generation)) return;
        NotificationPolicySnapshot? confirmed;
        try { confirmed = notifications.ReadConfirmedPolicies(owner); }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException)
        { return; }
        // A damaged saved policy confirms no mode: publish nothing, so the
        // sidebar treats every organization as unknown (not "not muted").
        if (confirmed is not { } policies) return;

        var states = new Dictionary<string, bool>(StringComparer.Ordinal);
        foreach (var item in feed.Sources)
        {
            if (item.OrganizationCode is { } code &&
                source.ExistingSidebarOrganizationRef(owner, generation, code) is { } reference)
                states[reference] = policies.For(item.PolicyKey) == NotificationSourceMode.DoNotDisturb;
        }
        lock (_sidebarPolicyGate)
        {
            if (_disposed || GameplayOwner() != (owner, generation) ||
                _sidebarPolicyGeneration == generation && _sidebarMuteStates.Count == states.Count &&
                states.All(pair => _sidebarMuteStates.TryGetValue(pair.Key, out var value) && value == pair.Value)) return;
            _sidebarPolicyGeneration = generation;
            _sidebarMuteStates = states;
            _dispatcher.PublishDomainEvent("communities.sidebarMuteChanged", generation,
                new { schemaVersion = 1, organizations = states });
        }
    }
    private void ConfirmNotificationCommunityDirectory(StarBridge.NativeBridge.BridgeAccountContext owner, long generation,
        long sequence, DateTimeOffset startedAt, IReadOnlyList<Overlay.InformationOverlayCommunityContent> rosters)
    {
        if (!_disposed) _communityNotifications?.ConfirmCommunityDirectory(owner, generation, rosters.Select(row => row.Code));
    }
    private void RevokeNotificationCommunity(StarBridge.NativeBridge.BridgeAccountContext owner, long generation, long sequence, string code)
    {
        if (!_disposed) _communityNotifications?.RevokeCommunity(owner, generation, code);
    }
    private void InvalidateCommunityNotifications(long _) {
        if (_disposed) return;
        _communityNotifications?.ObserveAccount();
        _communityNotifications?.Invalidate();
    }
    private void ObserveNotificationOfficialMembership(StarBridge.NativeBridge.BridgeAccountContext owner, long generation, string? source)
    {
        if (!_disposed) _communityNotifications?.ObserveOfficialMembership(owner, generation, source);
    }
    private void InvalidateOrganizationNotifications(StarBridge.NativeBridge.BridgeAccountContext owner, long generation)
    {
        if (!_disposed && GameplayOwner() == (owner, generation)) _communityNotifications?.Invalidate();
    }
}
