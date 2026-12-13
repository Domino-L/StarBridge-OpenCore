using System.Diagnostics;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Notifications.Wpf;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Notifications;

public sealed record PlayerActivityEnvironment(bool Known, bool AppBackground, bool GameRunning, bool OverlayRunning);

/// Reuses WPF's pure transition policy and the existing desktop sink. A bounded
/// local retry covers transiently unknown native environment state; it does not
/// poll the server or create a new account session, activation or unread state.
public sealed class PlayerActivityRuntime : IBridgeRequestDispatcher
{
    private static readonly TimeSpan UnknownEnvironmentGrace = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan UnknownEnvironmentRetry = TimeSpan.FromMilliseconds(250);
    private sealed record DeferredActivity(DesktopNotification Notice, long Since, Func<DesktopNotification?>? Rebuild = null);
    // Settled game cards are rebuilt from the sources still eligible at delivery time if
    // their delivery is parked, so a later revocation cannot ship stale fields (#67 R3).
    private readonly Dictionary<Guid, Func<DesktopNotification?>> _rebuilders = [];
    internal static TimeSpan OfflineSettle { get; set; } = TimeSpan.FromSeconds(20);
    private sealed record PendingOffline(DesktopNotification Notice, PlayerActivityMemberState? Before,
        long Since, TimeSpan Settle, Func<bool> Valid);
    private readonly Dictionary<string, PendingOffline> _offline = new(StringComparer.Ordinal);
    internal TimeSpan GameSettle { get; init; } = TimeSpan.FromSeconds(20);
    private sealed record PendingGame(Func<string[], PlayerActivityMemberState?, DesktopNotification>? Create, PlayerPresenceKind Target, long Since, Func<bool> Valid);
    // A source whose old observation was invalidated but whose replacement has not
    // arrived yet is neither evidence for nor against a settling game edge (#67 R2).
    internal TimeSpan GameReplacementGrace { get; init; } = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan GameReplacementPoll = TimeSpan.FromMilliseconds(250);
    private readonly Dictionary<string, PendingGame> _game = new(StringComparer.Ordinal);
    private readonly Dictionary<string, PlayerPresenceKind> _cancelledGame = new(StringComparer.Ordinal);
    private readonly Dictionary<string, PendingOffline> _returning = new(StringComparer.Ordinal);
    private readonly Dictionary<string, PlayerActivityMemberState> _lastMembers = new(StringComparer.Ordinal);
    private CancellationTokenSource? _offlineRetry;
    internal Task OfflineSettleWork { get; private set; } = Task.CompletedTask;
    private long? _observedGeneration;
    private readonly object _gate = new();
    private readonly PlayerActivityPreferencesStore _store;
    private readonly PlayerActivityPreferencesBridge _preferences;
    private readonly ApplicationPreferencesStore _appearance;
    private readonly Func<long> _generation;
    private readonly Func<PlayerActivityEnvironment> _environment;
    private readonly Func<long> _timestamp;
    private readonly TimeProvider _time;
    private readonly IDesktopNotificationSink? _sink;
    private readonly NotificationDeliveryJournal _delivery;
    private readonly GlobalQuietRuntime? _quiet;
    private bool QuietAllowsPresence() => _quiet is null || _quiet.Peek(QuietKind.CardPresence) == QuietAdmission.Allow;
    private readonly NotificationPolicyStore _policies;
    private Func<BridgeAccountContext?>? _policyOwner;
    private long _policyRevision = -1;
    public void ConfigurePolicyOwner(Func<BridgeAccountContext?> owner) { lock (_gate) { _policyOwner = owner; ResetLocked(); } }
    private readonly Dictionary<string, PlayerActivityObservation> _sources = new(StringComparer.Ordinal);
    private readonly Dictionary<string, DeferredActivity> _deferred = new(StringComparer.Ordinal);
    private PlayerActivityNotificationTracker _tracker = new();
    private string? _scope, _revision;
    private long _epoch, _lastTest;
    private long? _unknownEnvironmentAt;
    private CancellationTokenSource? _unknownRetry;
    private readonly Lifecycle.AsyncWorkRetirement _accountRetirement = new();
    private volatile bool _accountRetired;
    private volatile bool _disposed;
    public static IReadOnlyList<string> Capabilities { get; } = ["playerActivity.read", "playerActivity.save", "playerActivity.test",
        PlayerActivityPreferencesBridge.OfficialFleetCapability];
    // Internal audience mask: WPF bits 1/2/4 plus the separate main fleet key (TODO 75).
    private const int OfficialFleetScope = 8;
    private static int Effective(PlayerActivityPreferences value) => (value.Scope & 7) | (value.OfficialFleet ? OfficialFleetScope : 0);
    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
    public PlayerActivityRuntime(string root, Func<long> generation, IDesktopNotificationSink? sink,
        Func<PlayerActivityEnvironment> environment, Func<long>? timestamp = null, TimeProvider? time = null, GlobalQuietRuntime? quiet = null)
    {
        _store = new(root); _policies = new(root); _appearance = new(root); _generation = generation; _sink = sink; _environment = environment;
        _timestamp = timestamp ?? Stopwatch.GetTimestamp;
        _time = time ?? TimeProvider.System;
        _quiet = quiet;
        _delivery = new(root);
        _preferences = new(_store, generation, () => !_disposed && _sink is not null);
    }
    public bool ShouldObserve() => ShouldObserve(officialFleetOnly: false);
    internal bool ShouldObserveOfficialFleet() => ShouldObserve(officialFleetOnly: true);
    internal event Action? ObservationPreferencesChanged;

    private bool ShouldObserve(bool officialFleetOnly)
    {
        try {
            lock (_gate) {
                var saved = _store.Read();
                if (_revision is not null && (_revision != saved.Revision || _observedGeneration != _generation())) ResetLocked();
                return !_disposed && !_accountRetired && _sink is not null && saved.Value.Enabled && !saved.DoNotDisturb &&
                    (!officialFleetOnly || saved.Value.OfficialFleet);
            }
        }
        catch { return false; }
    }
    public void Observe(PlayerActivityObservation observation) => _ = ObserveAsync(observation);
    internal async Task ObserveAsync(PlayerActivityObservation observation)
    {
        using var work = _accountRetirement.Enter(default);
        if (work is null) return;
        try
        {
            List<DesktopNotification> output = [];
            NotificationDeliveryStage? observationStage = null;
            lock (_gate)
            {
                if (_disposed || _accountRetired || observation.Generation != _generation() || !observation.IsCurrent()) return;
                if (observation.Source is not ("friends" or "organization" or "officialFleet" or "room") ||
                    observation.Members.Length > 10000 || !observation.IsComplete) return;
                var saved = _store.Read();
                if (_scope != observation.Scope || _revision != saved.Revision || _observedGeneration != observation.Generation)
                { ResetLocked(); _scope = observation.Scope; _revision = saved.Revision; _observedGeneration = observation.Generation; }
                var policyRevision = Policies()?.Revision ?? -1;
                if (_policyRevision != policyRevision) { _tracker = new(); _epoch++; _held.Clear(); ClearOfflineLocked(); _policyRevision = policyRevision; _unknownEnvironmentAt = null; }
                if (_sources.TryGetValue(observation.SourceKey, out var previous) && previous.Sequence >= observation.Sequence) return;
                var firstSource = previous is null;
                // A stale observation of the same account generation is kept until its own source
                // replaces it, so a settling game edge can still tell a replacement is pending (#67 R3).
                foreach (var key in _sources.Where(pair => pair.Key != observation.SourceKey && !pair.Value.IsCurrent() &&
                        pair.Value.Generation != observation.Generation)
                    .Select(pair => pair.Key).ToArray())
                    _sources.Remove(key);
                var sourceChanged = firstSource || !SameObservedPresence(previous!.Members, observation.Members);
                _sources[observation.SourceKey] = observation;
                if (observation.Source == "officialFleet")
                {
                    var now = _timestamp();
                    if (observation.EstablishFleetBaseline || !observation.ConnectedFleet && previous is not null &&
                        (previous.ConnectedFleet || !_fleetSeenAt.TryGetValue(observation.SourceKey, out var seenBefore) ||
                            Stopwatch.GetElapsedTime(seenBefore, now) > FleetBaselineHold))
                        _fleetRebaseline.UnionWith(observation.Members.Select(m => m.MemberKey));
                    _fleetSeenAt[observation.SourceKey] = now;
                }
                ReconcileOfflineLocked(Effective(saved.Value));
                if (_game.Count > 0 || _cancelledGame.Count > 0)
                    ReconcileGameLocked(Members(Effective(saved.Value)), Effective(saved.Value));
                if (!QuietAllowsPresence())
                {
                    // Consume snapshots as a baseline while muted, including when the native environment is unknown.
                    _unknownRetry?.Cancel();
                    _unknownRetry = null;
                    _unknownEnvironmentAt = null;
                    _deferred.Clear();
                    _rebuilders.Clear();
                    ClearOfflineLocked();
                    _held.Clear();
                    _tracker.Evaluate(Members(Effective(saved.Value)), new NotificationSettings(), new PlayerActivityNotificationContext(true, false, false),
                        DateTimeOffset.UtcNow, establishBaselineOnly: true);
                    return;
                }
                var env = _environment();
                if (!env.Known)
                {
                    _unknownEnvironmentAt ??= _timestamp();
                    if (sourceChanged) observationStage = NotificationDeliveryStage.EnvironmentSuppressed;
                    EnsureUnknownRetryLocked();
                }
                else
                {
                    _unknownRetry?.Cancel();
                    _unknownRetry = null;
                    (output, observationStage) = EvaluateKnownLocked(observation, saved, env, sourceChanged, firstSource);
                    if (_unknownEnvironmentAt is not null) EnsureUnknownRetryLocked();
                }
            }
            await DeliverAsync(output, observationStage, work.Token).ConfigureAwait(false);
        }
        catch {
            // An unreadable policy cannot leave transition history that would
            // replay suppressed activity after storage becomes available again.
            lock (_gate) ResetLocked();
        }
    }
    private (List<DesktopNotification> Output, NotificationDeliveryStage? Stage) EvaluateKnownLocked(
        PlayerActivityObservation observation, PlayerActivityPreferencesSnapshot saved,
        PlayerActivityEnvironment env, bool sourceChanged, bool firstSource)
    {
        var output = new List<DesktopNotification>();
        NotificationDeliveryStage? stage = null;
        var members = Members(Effective(saved.Value));
        var settings = new NotificationSettings(
            EnablePlayerActivityNotifications: saved.Value.Enabled && !saved.DoNotDisturb,
            PlayerActivityScope: (PlayerActivityNotificationScope)((saved.Value.Scope & 7) | (saved.Value.OfficialFleet ? 2 : 0)),
            NotifyPlayerOnline: saved.Value.Online, NotifyPlayerOffline: saved.Value.Offline,
            // Observe both directions so a disabled direction still cancels its reverse.
            NotifyPlayerStartedGame: true, NotifyPlayerStoppedGame: true,
            PlayerActivityBackgroundOnly: saved.Value.BackgroundOnly,
            ReducePlayerActivityNotificationsInGame: saved.Value.ReduceInGame,
            // State edges are already deduplicated. A shared message-cue cooldown
            // must not swallow a new offline/online/game transition.
            NotificationCooldownSeconds: 0);
        var staleUnknown = _unknownEnvironmentAt is { } started &&
            Stopwatch.GetElapsedTime(started, _timestamp()) > UnknownEnvironmentGrace;
        _unknownEnvironmentAt = null;
        var returns = new List<(PlayerActivityMemberState Before, PlayerActivityMemberState After)>();
        ReconcileOfflineLocked(Effective(saved.Value));
        foreach (var (key, pending) in _returning)
        {
            var member = members.FirstOrDefault(m => m.Key == key);
            if (member is not null && pending.Valid())
                returns.Add((pending.Before!, member));
        }
        _returning.Clear();
        // Game transitions still settle when the environment suppresses cards.
        // Use the same tracker for both, then apply the environment to delivery.
        var context = new PlayerActivityNotificationContext(true, false, false);
        var environmentAllows = EnvironmentAllows(saved.Value, env);
        var staleFleet = StaleFleetBaselineLocked(members, Effective(saved.Value));
        var events = _tracker.Evaluate(staleFleet.Length == 0 ? members : [.. members, .. staleFleet], settings, context,
            DateTimeOffset.UtcNow, establishBaselineOnly: staleUnknown).ToList();
        // A held baseline never speaks: only current sources produce cards. A member whose last state
        // came only from the main fleet (current or held), and whom only another source lists now, is a
        // first sighting for that source: its edge against the main fleet state is dropped (R2 P1-2).
        // R3 P0-1: the main fleet shows private members as offline, so "still on the main fleet" means
        // a live (not offline) main fleet row; other sources count only with the filters Members() uses.
        var held = staleFleet.Select(member => member.Key).ToHashSet(StringComparer.Ordinal);
        var fleetNow = CurrentFleetKeysLocked(Effective(saved.Value));
        var fleetLiveNow = CurrentFleetKeysLocked(Effective(saved.Value), liveOnly: true);
        var otherNow = OtherSourceKeysLocked(Effective(saved.Value));
        var connectedOffline = new HashSet<string>(StringComparer.Ordinal);
        if ((Effective(saved.Value) & OfficialFleetScope) != 0)
        {
            var policies = Policies();
            foreach (var source in _sources.Values.Where(o => o.ConnectedFleet && o.IsCurrent()))
                foreach (var member in source.Members.Where(m => m.Presence == "offline" &&
                    !m.IsSelf && m.AllowsPresenceEvents && MemberAllowed(source, m, policies)))
                    connectedOffline.Add(member.MemberKey);
        }
        events.RemoveAll(activity => held.Contains(activity.MemberKey) || _fleetRebaseline.Contains(activity.MemberKey) ||
            _fleetOnlyLast.Contains(activity.MemberKey) && !fleetLiveNow.Contains(activity.MemberKey) &&
                !(activity.Kind == PlayerActivityNotificationKind.Offline && connectedOffline.Contains(activity.MemberKey)));
        var connectedBaseline = observation.EstablishFleetBaseline ? observation.Members.Select(m => m.MemberKey).ToHashSet() : null;
        _fleetRebaseline.Clear();
        _fleetOnlyLast.Clear();
        _fleetOnlyLast.UnionWith(fleetNow.Concat(held).Where(key => !otherNow.Contains(key)));
        // Treat a brief disconnection as continuous presence. Reuse the policy
        // for genuine game changes (including its silent Away transitions).
        foreach (var (before, after) in returns)
        {
            events.RemoveAll(activity => activity.MemberKey == after.Key);
            if (connectedBaseline?.Contains(after.Key) == true) continue;
            var continuity = new PlayerActivityNotificationTracker();
            _lastMembers[after.Key] = before;
            continuity.Evaluate([before], settings, context, DateTimeOffset.UtcNow, establishBaselineOnly: true);
            events.AddRange(continuity.Evaluate([after], settings, context, DateTimeOffset.UtcNow, establishBaselineOnly: staleUnknown));
        }
        if (!environmentAllows)
            events.RemoveAll(activity => !PlayerActivityNotificationTracker.IsGameTransition(activity.Kind));
        if ((events.Count == 0 || !environmentAllows) && sourceChanged)
            stage = firstSource || staleUnknown
                ? NotificationDeliveryStage.BaselineEstablished : NotificationDeliveryStage.NoFreshEvent;
        ReconcileGameLocked(members, Effective(saved.Value));
        events.RemoveAll(activity => PlayerActivityNotificationTracker.IsGameTransition(activity.Kind) &&
            _cancelledGame.ContainsKey(activity.MemberKey));
        _cancelledGame.Clear();
        var offlineSince = _timestamp();
        foreach (var activity in events)
        {
            if (_quiet?.Admit(QuietKind.CardPresence) is QuietAdmission.Hold or QuietAdmission.Drop) continue;
            var epoch = _epoch;
            var revision = saved.Revision;
            var expected = members.Single(m => m.Key == activity.MemberKey).Presence;
            var game = PlayerActivityNotificationTracker.IsGameTransition(activity.Kind);
            var enabled = environmentAllows && (activity.Kind switch {
                PlayerActivityNotificationKind.StartedGame => saved.Value.StartedGame,
                PlayerActivityNotificationKind.StoppedGame => saved.Value.StoppedGame,
                _ => true
            });
            var connectedOfflineEdge = activity.Kind == PlayerActivityNotificationKind.Offline && connectedOffline.Contains(activity.MemberKey);
            // R1 P1-1/P2-1 (scheduler 11-24): an offline card that a friend, organization or room source
            // speaks for keeps exactly that card: no main fleet label, so the label set cannot change when
            // r54 drops the member inside the settle window, and the card stays in its own lane.
            string[] Labels()
            {
                var labels = SourceLabels(activity.MemberKey, Effective(saved.Value), connectedOfflineEdge);
                return activity.Kind == PlayerActivityNotificationKind.Offline && labels.Any(label => label != "officialFleet")
                    ? labels.Where(label => label != "officialFleet").ToArray() : labels;
            }
            var sources = Labels();
            // TODO 75 R1 P2-1: the relay shows private or unavailable main fleet members as offline,
            // so a main-fleet-only offline edge is a baseline, never a card.
            if (activity.Kind == PlayerActivityNotificationKind.Offline && !connectedOfflineEdge && sources.All(label => label == "officialFleet") &&
                (sources.Length != 0 || !otherNow.Contains(activity.MemberKey))) continue;
            var organizationLease = game ? null : OrganizationLease(activity.MemberKey, Effective(saved.Value));
            var policyRevision = _policyRevision;
            var owner = _policyOwner?.Invoke();
            bool Valid() => !_disposed && !_accountRetired && epoch == _epoch && observation.Generation == _generation() &&
                Equals(_policyOwner?.Invoke(), owner) && (organizationLease?.Invoke() ?? true) && (Policies()?.Revision ?? -1) == policyRevision &&
                _store.Read().Revision == revision && QuietAllowsPresence() && ShouldObserve() &&
                // A settling game edge may briefly have no current source while one is being
                // replaced (#67 R3); eligibility is required again when the card is delivered.
                (game || Labels().SequenceEqual(sources));
            DesktopNotification MakeNotice(string[] labels, PlayerActivityMemberState? shown = null)
            {
                // Once the game edge settles, capture the policy window for the
                // sources still eligible to deliver this card.
                var deliveryLease = game ? OrganizationLease(activity.MemberKey, Effective(saved.Value)) : null;
                bool Current()
                {
                    lock (_gate)
                    {
                        if (_disposed || epoch != _epoch || observation.Generation != _generation()) return false;
                        try { return Valid() && (deliveryLease?.Invoke() ?? true) && EnvironmentAllows(saved.Value) &&
                            Members(Effective(saved.Value)).Any(m => m.Key == activity.MemberKey && m.Presence == expected); }
                        catch { return false; }
                    }
                }
                // A settled game card shows the member as the still-eligible sources
                // present them now, never fields only a since-revoked source carried (#67 R2).
                var shownActivity = shown is null ? activity : activity with {
                    GameId = shown.GameId, Callsign = shown.Callsign, DisplayName = shown.DisplayName,
                    AvatarSource = shown.AvatarSource };
                return Create(shownActivity, saved.Value, false, Current, labels);
            }
            if (activity.Kind == PlayerActivityNotificationKind.Offline)
            {
                // Without a prior state the card is still held and delivered; it only skips return pairing.
                _offline[activity.MemberKey] = new(MakeNotice(sources, null),
                    _lastMembers.TryGetValue(activity.MemberKey, out var before) ? before : null, offlineSince, OfflineSettle, Valid);
            }
            else if (game && GameSettle > TimeSpan.Zero)
                _game[activity.MemberKey] = new(enabled ? MakeNotice : null, expected, offlineSince, Valid);
            else if (enabled) output.Add(MakeNotice(sources, null));
        }
        // Keep the previous stable state while a game edge is still settling.
        var activeKeys = members.Select(member => member.Key).ToHashSet(StringComparer.Ordinal);
        foreach (var key in _lastMembers.Keys.Where(key => !activeKeys.Contains(key)).ToArray())
            _lastMembers.Remove(key);
        foreach (var member in members)
            if (!_game.ContainsKey(member.Key)) _lastMembers[member.Key] = member;
        EnsureOfflineRetryLocked(Effective(saved.Value));
        foreach (var (key, pending) in _deferred.ToArray())
        {
            if (Stopwatch.GetElapsedTime(pending.Since, _timestamp()) > UnknownEnvironmentGrace ||
                output.Any(notice => notice.Activity?.MemberKey == key))
            {
                _deferred.Remove(key);
                continue;
            }
            var current = pending.Notice.IsCurrent();
            if (!current)
            {
                var environmentUnknown = false;
                try { environmentUnknown = !_environment().Known; } catch { environmentUnknown = true; }
                if (environmentUnknown)
                {
                    _unknownEnvironmentAt ??= pending.Since;
                    continue;
                }
                // The first guard may have seen a one-read native gap. A
                // recovered environment is not grounds to discard a still-
                // current card, but all identity/privacy guards run again.
                current = pending.Notice.IsCurrent();
            }
            _deferred.Remove(key);
            if (pending.Rebuild is { } rebuild)
            {
                if (rebuild() is { } rebuilt && rebuilt.IsCurrent())
                {
                    // A rebuilt card that is parked again keeps rebuilding at its next delivery.
                    _rebuilders[rebuilt.Id] = rebuild;
                    output.Add(rebuilt);
                }
            }
            else if (current) output.Add(pending.Notice);
        }
        return (GroupLocked(output, Effective(saved.Value)), stage);
    }
    private void ClearOfflineLocked()
    {
        _offlineRetry?.Cancel(); _offlineRetry = null; _offline.Clear(); _returning.Clear(); _lastMembers.Clear();
        _game.Clear(); _cancelledGame.Clear(); _rebuilders.Clear();
    }
    private void ReconcileOfflineLocked(int scope)
    {
        if (_offline.Count == 0 && _returning.Count == 0) return;
        var members = Members(scope).ToDictionary(m => m.Key, StringComparer.Ordinal);
        foreach (var (key, pending) in _returning.ToArray())
            if (!members.TryGetValue(key, out var member) || member.Presence == PlayerPresenceKind.Offline || !pending.Valid())
                _returning.Remove(key);
        foreach (var (key, pending) in _offline.ToArray())
        {
            if (!members.TryGetValue(key, out var member) || !pending.Valid()) { _offline.Remove(key); continue; }
            if (member.Presence == PlayerPresenceKind.Offline) continue;
            _offline.Remove(key);
            // Record the arrival time even if native environment detection is
            // temporarily unknown; a later retry must not invent an Online edge.
            if (pending.Before is not null && Stopwatch.GetElapsedTime(pending.Since, _timestamp()) < pending.Settle) _returning[key] = pending;
        }
    }
    private HashSet<string> ReplacingMembersLocked(int scope)
    {
        var generation = _generation();
        return _sources.Values.Where(o => !o.IsCurrent() && o.Generation == generation &&
                (scope & (o.Source == "friends" ? 4 : o.Source == "organization" ? 2 : o.Source == "officialFleet" ? OfficialFleetScope : 1)) != 0)
            .SelectMany(o => o.Members.Select(m => m.MemberKey)).ToHashSet(StringComparer.Ordinal);
    }
    private bool AwaitingReplacementLocked(string key, PendingGame pending, HashSet<string> replacing, long? now = null) =>
        replacing.Contains(key) && pending.Valid() &&
        Stopwatch.GetElapsedTime(pending.Since, now ?? _timestamp()) < GameSettle + GameReplacementGrace;
    private void ReconcileGameLocked(PlayerActivityMemberState[] members, int scope)
    {
        if (_game.Count == 0 && _cancelledGame.Count == 0) return;
        var replacing = _game.Count > 0 ? ReplacingMembersLocked(scope) : [];
        var current = members.ToDictionary(member => member.Key, member => member.Presence);
        foreach (var (key, reverted) in _cancelledGame.ToArray())
            if (!current.TryGetValue(key, out var presence) || presence != reverted)
                _cancelledGame.Remove(key);
        foreach (var (key, pending) in _game.ToArray())
        {
            var present = current.TryGetValue(key, out var presence);
            if (present && presence == pending.Target && pending.Valid()) continue;
            if (AwaitingReplacementLocked(key, pending, replacing)) continue;
            _game.Remove(key);
            if (present && presence is (PlayerPresenceKind.AppOnline or PlayerPresenceKind.InGame) &&
                presence != pending.Target && Stopwatch.GetElapsedTime(pending.Since, _timestamp()) < GameSettle)
                _cancelledGame[key] = presence;
        }
    }

    private void EnsureOfflineRetryLocked(int scope)
    {
        if (_offline.Count == 0 && _game.Count == 0 || _offlineRetry is not null || _disposed || _accountRetired) return;
        var work = _accountRetirement.Enter(default);
        if (work is null) return;
        var retry = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
        _offlineRetry = retry;
        OfflineSettleWork = FlushOfflineAsync(scope, _epoch, retry, work);
    }
    private async Task FlushOfflineAsync(int scope, long epoch, CancellationTokenSource retry,
        Lifecycle.AsyncWorkRetirement.Lease work)
    {
        using var admission = work;
        try
        {
            while (true)
            {
                TimeSpan remaining;
                lock (_gate)
                {
                    if (_disposed || _accountRetired || epoch != _epoch || _offlineRetry != retry || _offline.Count == 0 && _game.Count == 0) return;
                    var planned = _timestamp();
                    remaining = _offline.Values.Select(p => p.Settle - Stopwatch.GetElapsedTime(p.Since, planned))
                        .Concat(_game.Values.Select(p => GameSettle - Stopwatch.GetElapsedTime(p.Since, planned) is var left &&
                            left > TimeSpan.Zero ? left : GameReplacementPoll)).Min();
                }
                // Timers truncate to whole milliseconds and may wake a fraction early; round up so
                // a round never wakes before the earliest hold, then judge it against one instant (#78).
                var wait = remaining > TimeSpan.Zero
                    ? TimeSpan.FromMilliseconds(Math.Ceiling(remaining.TotalMilliseconds)) : TimeSpan.FromMilliseconds(1);
                // Always yield, including a shortened zero-duration test hold.
                await Task.Delay(wait, _time, retry.Token).ConfigureAwait(false);
                List<DesktopNotification> output = [];
                lock (_gate)
                {
                    if (_disposed || _accountRetired || epoch != _epoch || _offlineRetry != retry) return;
                    // One instant per round: members who went offline together are taken together
                    // or wait together, never split by re-reading the clock per member (#78).
                    var now = _timestamp();
                    foreach (var (key, pending) in _offline.ToArray())
                    {
                        if (!pending.Valid()) { _offline.Remove(key); continue; }
                        if (Stopwatch.GetElapsedTime(pending.Since, now) < pending.Settle) continue;
                        _offline.Remove(key);
                        // DeliverAsync re-checks IsCurrent and parks a card whose native environment is
                        // momentarily unknown, so an expired hold is never silently lost here.
                        output.Add(pending.Notice);
                    }
                    var members = _game.Count > 0 ? Members(scope) : [];
                    if (_game.Count > 0) ReconcileGameLocked(members, scope);
                    var replacing = _game.Count > 0 ? ReplacingMembersLocked(scope) : [];
                    foreach (var member in members)
                    {
                        var key = member.Key;
                        if (!_game.TryGetValue(key, out var pending)) continue;
                        if (Stopwatch.GetElapsedTime(pending.Since, now) < GameSettle) continue;
                        // Wait for a source that is being replaced instead of settling on a partial view.
                        if (AwaitingReplacementLocked(key, pending, replacing, now)) continue;
                        _game.Remove(key);
                        _lastMembers[key] = member;
                        var labels = SourceLabels(key, scope);
                        if (pending.Create is { } create && labels.Length > 0 && pending.Valid())
                        {
                            var card = create(labels, member);
                            var target = pending.Target;
                            _rebuilders[card.Id] = () =>
                            {
                                var shownNow = Members(scope).FirstOrDefault(m => m.Key == key);
                                var nowLabels = SourceLabels(key, scope);
                                return shownNow is null || shownNow.Presence != target || nowLabels.Length == 0 || !pending.Valid()
                                    ? null : create(nowLabels, shownNow);
                            };
                            output.Add(card);
                        }
                    }
                    // A pending edge whose member is in no current source settles only after
                    // the replacement grace; Reconcile has already cancelled contradicted ones.
                    foreach (var (key, pending) in _game.ToArray())
                        if (!members.Any(m => m.Key == key) && !AwaitingReplacementLocked(key, pending, replacing, now))
                            _game.Remove(key);
                    output = GroupLocked(output, scope);
                }
                await DeliverAsync(output, null, retry.Token).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) { }
        catch { lock (_gate) { if (_offlineRetry == retry) { _offline.Clear(); _game.Clear(); _cancelledGame.Clear(); } } }
        finally
        {
            lock (_gate) {
                if (_offlineRetry == retry) { _offlineRetry = null; EnsureOfflineRetryLocked(scope); }
            }
            retry.Dispose();
        }
    }
    // 0.7.3 (user 11-06: "合成一张"): within 60 s the first two members coming online get their own
    // card; from the third on, arrivals are held briefly and shown as one card ("3 位成员上线 · 在线 5/12").
    // Going offline follows the same rule. Cards already shown are never taken back.
    internal static TimeSpan GroupHold { get; set; } = TimeSpan.FromSeconds(10);
    private static readonly TimeSpan GroupWindow = TimeSpan.FromSeconds(60);
    private const int GroupFrom = 3;
    // 0.7.4 TODO 75 (user 11-22): cards whose leading source is the main fleet group from 2 people in
    // 60 s, for every kind; a grouped main fleet card of one kind shows at most once per 5 minutes and
    // later arrivals wait and join it. No per-member limit; friends, room and organization unchanged.
    private const int FleetGroupFrom = 2;
    internal static TimeSpan FleetGroupGap { get; set; } = TimeSpan.FromMinutes(5);
    private readonly Dictionary<string, long> _lastFleetGroup = new(StringComparer.Ordinal);
    private static bool FleetLane(DesktopNotification notice) =>
        notice.Activity?.Sources is { } sources && !sources.Contains("friends") && sources.Contains("officialFleet");
    // Who got a card of each kind in the last minute; one member counts once however often they flap.
    private readonly Dictionary<string, List<(long At, string Member)>> _recentCards = new(StringComparer.Ordinal);
    private static string MemberOf(DesktopNotification notice) => notice.Activity?.MemberKey ?? notice.Id.ToString("N");
    private readonly Dictionary<string, List<DesktopNotification>> _held = new(StringComparer.Ordinal);
    private List<DesktopNotification> GroupLocked(List<DesktopNotification> output, int scope)
    {
        var now = _timestamp();
        var held = new HashSet<DesktopNotification>(ReferenceEqualityComparer.Instance);
        foreach (var (kind, fleet) in new[] { ("Online", false), ("Offline", false),
            ("Online", true), ("Offline", true), ("StartedGame", true), ("StoppedGame", true) })
        {
            var fresh = output.Where(notice => !notice.Test && notice.Activity?.Kind == kind && FleetLane(notice) == fleet).ToList();
            if (fresh.Count == 0) continue;
            var key = fleet ? "fleet:" + kind : kind;
            if (!_recentCards.TryGetValue(key, out var recent)) _recentCards[key] = recent = [];
            recent.RemoveAll(card => Stopwatch.GetElapsedTime(card.At, now) > GroupWindow);
            if (_held.TryGetValue(key, out var waiting)) waiting.AddRange(fresh);
            else if (recent.Select(card => card.Member).Concat(fresh.Select(MemberOf)).Distinct(StringComparer.Ordinal).Count() >=
                (fleet ? FleetGroupFrom : GroupFrom))
            {
                if (!ScheduleGroupLocked(key, scope)) continue;
                _held[key] = fresh;
            }
            else { recent.AddRange(fresh.Select(notice => (now, MemberOf(notice)))); continue; }
            held.UnionWith(fresh);
        }
        return held.Count == 0 ? output : output.Where(notice => !held.Contains(notice)).ToList();
    }
    private bool ScheduleGroupLocked(string kind, int scope)
    {
        if (_disposed || _accountRetired) return false;
        var work = _accountRetirement.Enter(default);
        if (work is null) return false;
        var hold = GroupHold;
        if (kind.StartsWith("fleet:", StringComparison.Ordinal) && _lastFleetGroup.TryGetValue(kind, out var last))
        {
            var wait = FleetGroupGap - Stopwatch.GetElapsedTime(last, _timestamp());
            if (wait > hold) hold = wait;
        }
        _ = FlushGroupAsync(kind, scope, _epoch, work, hold);
        return true;
    }
    private async Task FlushGroupAsync(string kind, int scope, long epoch, Lifecycle.AsyncWorkRetirement.Lease work, TimeSpan hold)
    {
        using var admission = work;
        try
        {
            await Task.Delay(hold, work.Token).ConfigureAwait(false);
            List<DesktopNotification> output = [];
            lock (_gate)
            {
                if (_disposed || _accountRetired || epoch != _epoch || !_held.Remove(kind, out var held)) return;
                var live = held.Where(notice => notice.IsCurrent())
                    .GroupBy(MemberOf, StringComparer.Ordinal)
                    .Select(group => group.Last()).ToList();
                if (live.Count == 0) return;
                var now = _timestamp();
                if (!_recentCards.TryGetValue(kind, out var recent)) _recentCards[kind] = recent = [];
                recent.AddRange(live.Select(notice => (now, MemberOf(notice))));
                if (live.Count > 1 && kind.StartsWith("fleet:", StringComparison.Ordinal)) _lastFleetGroup[kind] = now;
                output.Add(live.Count == 1 ? live[0] : Grouped(live, Members(scope)));
            }
            await DeliverAsync(output, null, work.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) { }
        catch { /* A grouped card is optional; ordinary activity keeps working. */ }
    }
    internal static DesktopNotification Grouped(IReadOnlyList<DesktopNotification> live, IReadOnlyCollection<PlayerActivityMemberState> members)
    {
        var first = live[0];
        var names = live.Select(notice => notice.Activity!).Select(activity =>
            string.IsNullOrWhiteSpace(activity.Callsign) ? activity.GameId : activity.Callsign)
            .Where(name => !string.IsNullOrWhiteSpace(name)).ToArray();
        var sources = live.SelectMany(notice => notice.Activity!.Sources ?? []).Distinct(StringComparer.Ordinal)
            .OrderBy(label => label == "friends" ? 0 : label == "room" ? 2 : 1).ThenBy(label => label, StringComparer.Ordinal).ToArray();
        var content = first.Activity! with { Callsign = "", GameId = "", AvatarImageData = null, MemberKey = null, Sources = sources };
        content = content with {
            GroupNames = names,
            OnlineNow = members.Count(member => member.Presence != PlayerPresenceKind.Offline),
            Tracked = members.Count
        };
        // The card names everyone in it, so it stays only while every one of them is still valid
        // (no one went invisible, paused sharing or changed state again).
        return first with { Id = Guid.NewGuid(), Activity = content, IsCurrent = () => live.All(notice => notice.IsCurrent()) };
    }
    private void EnsureUnknownRetryLocked()
    {
        if (_unknownRetry is not null || _disposed || _accountRetired) return;
        var work = _accountRetirement.Enter(default);
        if (work is null) return;
        var retry = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
        _unknownRetry = retry;
        _ = RetryUnknownEnvironmentAsync(retry, _epoch, work);
    }
    private async Task RetryUnknownEnvironmentAsync(CancellationTokenSource retry, long epoch,
        Lifecycle.AsyncWorkRetirement.Lease work)
    {
        using var admission = work;
        try
        {
            while (true)
            {
                await Task.Delay(UnknownEnvironmentRetry, retry.Token).ConfigureAwait(false);
                List<DesktopNotification> output;
                NotificationDeliveryStage? stage;
                lock (_gate)
                {
                    if (_disposed || _accountRetired || _unknownRetry != retry || _epoch != epoch || _unknownEnvironmentAt is not { } started)
                        return;
                    PlayerActivityEnvironment env;
                    try { env = _environment(); }
                    catch { env = new(false, false, false, false); }
                    if (!env.Known)
                    {
                        if (Stopwatch.GetElapsedTime(started, _timestamp()) <= UnknownEnvironmentGrace) continue;
                        _deferred.Clear();
                        return;
                    }
                    var observation = _sources.Values.FirstOrDefault(value => value.Generation == _generation() && value.IsCurrent());
                    if (observation is null) return;
                    var saved = _store.Read();
                    if (saved.Revision != _revision || (Policies()?.Revision ?? -1) != _policyRevision || !ShouldObserve()) return;
                    (output, stage) = EvaluateKnownLocked(observation, saved, env, false, false);
                    if (_unknownEnvironmentAt is null) _unknownRetry = null;
                }
                await DeliverAsync(output, stage, retry.Token).ConfigureAwait(false);
                lock (_gate) { if (_unknownRetry != retry || _unknownEnvironmentAt is null) return; }
            }
        }
        catch (OperationCanceledException) { }
        catch { /* A failed optional retry must not affect ordinary social reads. */ }
        finally
        {
            lock (_gate) { if (_unknownRetry == retry) _unknownRetry = null; }
            retry.Dispose();
        }
    }
    private async Task DeliverAsync(List<DesktopNotification> output, NotificationDeliveryStage? observationStage, CancellationToken token)
    {
        if (_accountRetired || token.IsCancellationRequested) return;
        if (observationStage is { } stage)
            _delivery.Record(NotificationDeliveryChannel.Activity, stage, Guid.NewGuid().ToString("N"),
                result: stage == NotificationDeliveryStage.EnvironmentSuppressed ? "environmentUnknown" : "sourceChanged");
        foreach (var notice in output)
        {
            if (_accountRetired || token.IsCancellationRequested) return;
            var trace = notice.Id.ToString("N");
            Func<DesktopNotification?>? rebuild;
            lock (_gate) _rebuilders.Remove(notice.Id, out rebuild);
            _delivery.Record(NotificationDeliveryChannel.Activity, NotificationDeliveryStage.FreshEvent, trace,
                result: notice.Activity?.Kind);
            if (!QuietAllowsPresence()) continue;
            var sink = _sink;
            var canSubmit = sink is not null && notice.IsCurrent();
            if (!canSubmit) {
                var environmentUnknown = false;
                try { environmentUnknown = !_environment().Known; } catch { environmentUnknown = true; }
                if (sink is not null && environmentUnknown && notice.Activity?.MemberKey is { } key)
                {
                    lock (_gate) {
                        _deferred[key] = new(notice, _timestamp(), rebuild);
                        _unknownEnvironmentAt ??= _timestamp();
                        EnsureUnknownRetryLocked();
                    }
                    _delivery.Record(NotificationDeliveryChannel.Activity, NotificationDeliveryStage.EnvironmentSuppressed,
                        trace, result: "environmentUnknown");
                }
                else if (sink is not null && notice.IsCurrent()) canSubmit = true;
                else _delivery.Record(NotificationDeliveryChannel.Activity, NotificationDeliveryStage.Stale, trace,
                    result: "expired");
            }
            if (!canSubmit) continue;
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(1));
            // Uncertain submission never retries or falls through to a second channel.
            try {
                var result = await sink!.TryPresentDetailedAsync(notice, deadline.Token).ConfigureAwait(false);
                _delivery.Record(NotificationDeliveryChannel.Activity,
                    result.Submitted ? NotificationDeliveryStage.NativeAccepted : NotificationDeliveryStage.NativeRejected,
                    trace, sink.DiagnosticTransport, result.Reason);
            } catch {
                _delivery.Record(NotificationDeliveryChannel.Activity, NotificationDeliveryStage.Failed,
                    trace, sink!.DiagnosticTransport, "unavailable");
            }
        }
    }
    private static bool SameObservedPresence(PlayerActivityObservedMember[] before, PlayerActivityObservedMember[] after)
    {
        if (before.Length != after.Length) return false;
        return before.OrderBy(member => member.MemberKey, StringComparer.Ordinal)
            .Zip(after.OrderBy(member => member.MemberKey, StringComparer.Ordinal))
            .All(pair => pair.First.MemberKey == pair.Second.MemberKey &&
                pair.First.Presence == pair.Second.Presence &&
                pair.First.AllowsPresenceEvents == pair.Second.AllowsPresenceEvents);
    }
    // TODO 75 R1 P2-2: a main fleet read is refreshed only when something changes, so its observation
    // can age past 45 s between reads. Keep those members' last state as a tracker baseline while no
    // current source lists them; otherwise any other source's evaluation in the gap would drop them and
    // the next read would only re-baseline, losing the very change that triggered it.
    // Held at most this long after the main fleet observation arrived (R2 P1-2): long enough to span a
    // change-driven re-read while the page or overlay is open, never hours after it closed.
    internal static TimeSpan FleetBaselineHold { get; set; } = TimeSpan.FromMinutes(3);
    private readonly Dictionary<string, long> _fleetSeenAt = new(StringComparer.Ordinal);
    private readonly HashSet<string> _fleetOnlyLast = new(StringComparer.Ordinal);
    private readonly HashSet<string> _fleetRebaseline = new(StringComparer.Ordinal);
    private HashSet<string> CurrentFleetKeysLocked(int scope, bool liveOnly = false)
    {
        if ((scope & OfficialFleetScope) == 0) return [];
        var policies = Policies();
        return _sources.Values.Where(o => o.Source == "officialFleet" && o.IsCurrent())
            .SelectMany(o => o.Members.Where(m => MemberAllowed(o, m, policies) && !m.IsSelf && m.AllowsPresenceEvents &&
                (m.Presence is "online" or "inGame" or "away" || !liveOnly && m.Presence == "offline"))
                .Select(m => m.MemberKey))
            .ToHashSet(StringComparer.Ordinal);
    }
    // Members listed by a current non-fleet source, filtered exactly like Members().
    private HashSet<string> OtherSourceKeysLocked(int scope)
    {
        var policies = Policies();
        return _sources.Values.Where(o => o.Source != "officialFleet" && o.IsCurrent() &&
                (scope & (o.Source == "friends" ? 4 : o.Source == "organization" ? 2 : 1)) != 0)
            .SelectMany(o => o.Members.Where(m => MemberAllowed(o, m, policies) && !m.IsSelf && m.AllowsPresenceEvents &&
                m.Presence is "online" or "inGame" or "away" or "offline").Select(m => m.MemberKey))
            .ToHashSet(StringComparer.Ordinal);
    }
    private bool MemberAllowed(PlayerActivityObservation observation, PlayerActivityObservedMember member, NotificationPolicySnapshot? policies) =>
        _policyOwner == null || policies != null &&
            (observation.Source == "organization" ? member.PolicySources?.Any(key => OrganizationAllows(policies, key)) == true :
                observation.Source == "officialFleet"
                    ? member.PolicySources?.Any(key => policies.For(key) == NotificationSourceMode.Normal) == true
                    : policies.For(observation.Source) == NotificationSourceMode.Normal);
    private PlayerActivityMemberState[] StaleFleetBaselineLocked(PlayerActivityMemberState[] current, int scope)
    {
        if ((scope & OfficialFleetScope) == 0) return [];
        var generation = _generation();
        var now = _timestamp();
        var policies = Policies();
        bool Allowed(PlayerActivityObservedMember member) => _policyOwner == null || policies != null &&
            member.PolicySources?.Any(key => policies.For(key) == NotificationSourceMode.Normal) == true;
        var present = current.Select(member => member.Key).ToHashSet(StringComparer.Ordinal);
        return _sources.Values.Where(o => o.Source == "officialFleet" && !o.ConnectedFleet && o.Generation == generation && !o.IsCurrent() &&
                _fleetSeenAt.TryGetValue(o.SourceKey, out var seen) && Stopwatch.GetElapsedTime(seen, now) <= FleetBaselineHold)
            .SelectMany(o => o.Members)
            .Where(m => !m.IsSelf && m.AllowsPresenceEvents && Allowed(m) &&
                m.Presence is "online" or "inGame" or "away" or "offline" && present.Add(m.MemberKey))
            .Select(m => new PlayerActivityMemberState(m.MemberKey, m.GameId, m.Callsign,
                string.IsNullOrWhiteSpace(m.Callsign) ? m.GameId : m.Callsign, "", m.AvatarImageData, null,
                m.Presence switch { "online" => PlayerPresenceKind.AppOnline, "inGame" => PlayerPresenceKind.InGame,
                    "away" => PlayerPresenceKind.Away, _ => PlayerPresenceKind.Offline }, false, true, true, false, false))
            .ToArray();
    }
    private PlayerActivityMemberState[] Members(int scope)
    {
        var policies = Policies();
        bool Allowed(PlayerActivityObservation observation, PlayerActivityObservedMember member) => MemberAllowed(observation, member, policies);
        var valid = _sources.Values.Where(o => o.IsCurrent() &&
            (scope & (o.Source == "friends" ? 4 : o.Source == "organization" ? 2 : o.Source == "officialFleet" ? OfficialFleetScope : 1)) != 0);
        return valid.SelectMany(o => o.Members.Where(m => Allowed(o, m) && !m.IsSelf && m.AllowsPresenceEvents &&
                m.Presence is "online" or "inGame" or "away" or "offline")
            .Select(m => (Member: m, Observation: o)))
            .GroupBy(row => row.Member.MemberKey, StringComparer.Ordinal).Select(group =>
            {
                // Sequence orders reads within a source, not the freshness of
                // different sources. Prefer the explicit friend-live projection,
                // then the official realtime page, then room and organization.
                // Retain the authorized audience labels for this same account.
                // An offline main fleet row may be only private or unavailable to the main fleet:
                // it never outranks a room or organization row that sees the member (R2 P1-1).
                var selected = group.OrderByDescending(row => row.Observation.Source switch {
                        "friends" => 4, "officialFleet" => row.Member.Presence == "offline" ? 0 : 3, "room" => 2, _ => 1
                    }).ThenByDescending(row => row.Observation.Sequence).First().Member;
                return new PlayerActivityMemberState(selected.MemberKey, selected.GameId, selected.Callsign,
                    string.IsNullOrWhiteSpace(selected.Callsign) ? selected.GameId : selected.Callsign, "", selected.AvatarImageData,
                    null, selected.Presence switch { "online" => PlayerPresenceKind.AppOnline, "inGame" => PlayerPresenceKind.InGame,
                        "away" => PlayerPresenceKind.Away, _ => PlayerPresenceKind.Offline }, false, true,
                    group.Any(r => r.Observation.Source is "organization" or "officialFleet"), group.Any(r => r.Observation.Source == "friends"),
                    group.Any(r => r.Observation.Source == "room"));
            }).ToArray();
    }
    private string[] SourceLabels(string memberKey, int scope, bool includeConnectedOffline = false)
    {
        var labels = new List<string>();
        var policies = Policies();
        bool Allowed(string key) => _policyOwner == null || policies != null && (key.StartsWith("organization:", StringComparison.Ordinal)
            ? OrganizationAllows(policies, key) : policies.For(key) == NotificationSourceMode.Normal);
        foreach (var source in _sources.Values.Where(o => o.IsCurrent()))
        foreach (var member in source.Members.Where(m => m.MemberKey == memberKey && !m.IsSelf && m.AllowsPresenceEvents &&
            m.Presence is "online" or "inGame" or "away" or "offline")) {
            if (source.Source == "friends" && (scope & 4) != 0 && Allowed("friends")) labels.Add("friends");
            if (source.Source == "room" && (scope & 1) != 0 && Allowed("room")) labels.Add("room");
            // Only r54 disappearance can label an offline card. Legacy offline rows are baseline-only.
            if (source.Source == "officialFleet" && (scope & OfficialFleetScope) != 0 &&
                (member.Presence != "offline" || includeConnectedOffline && source.ConnectedFleet) &&
                member.PolicySources?.Any(Allowed) == true)
                labels.Add("officialFleet");
            if (source.Source == "organization" && (scope & 2) != 0)
                foreach (var organization in member.Organizations ?? [])
                    if (Allowed(organization.PolicySource)) labels.Add("organization:" + organization.Name);
        }
        return labels.Distinct(StringComparer.Ordinal).OrderBy(label => label == "friends" ? 0 : label == "room" ? 2 : 1)
            .ThenBy(label => label, StringComparer.Ordinal).ToArray();
    }
    private DesktopNotification Create(PlayerActivityDesktopNotification activity, PlayerActivityPreferences settings, bool test, Func<bool> current, string[]? sources = null)
    {
        var appearance = _appearance.Load().Snapshot;
        var notice = new DesktopNotification(Guid.NewGuid(), test, 0, 0, "fullContent", settings.Position switch {
                0 => "topLeft", 1 => "bottomLeft", 2 => "topRight", _ => "bottomRight" },
            appearance.LocaleOverride ?? System.Globalization.CultureInfo.CurrentUICulture.Name,
            appearance.AppearanceMode, current, appearance.MotionPreference == "reduce", null,
            new(activity.Callsign, activity.GameId, activity.Kind.ToString(), activity.AudienceText, activity.AvatarSource,
                activity.MemberKey, test ? ["friends", "room"] : sources),
            settings.BackgroundOnly);
        if (test) return notice;
        var trace = notice.Id.ToString("N");
        return notice with { Diagnostic = outcome => _delivery.Record(NotificationDeliveryChannel.Activity,
            NotificationDeliveryStage.NativeLifecycle, trace, _sink?.DiagnosticTransport, outcome) };
    }
    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        if (request.Name != "playerActivity.test")
        {
            var result = await _preferences.DispatchAsync(request, token);
            if (request.Name == "playerActivity.save") ObservationPreferencesChanged?.Invoke();
            return result;
        }
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request); BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (_disposed || request.AccountContext is not null || request.MessageType != BridgeMessageTypes.Request ||
                request.SessionGeneration != _generation() || request.Payload.EnumerateObject().Count() != 1 ||
                request.Payload.GetProperty("schemaVersion").GetInt32() != 1) throw new ArgumentException();
            DesktopNotification notice;
            lock (_gate)
            {
                var now = Stopwatch.GetTimestamp();
                if (_lastTest != 0 && Stopwatch.GetElapsedTime(_lastTest, now) < TimeSpan.FromSeconds(2)) throw new InvalidOperationException();
                _lastTest = now;
                var saved = _store.Read();
                if (saved.DoNotDisturb || _sink is null) throw new InvalidOperationException();
                notice = Create(new(PlayerActivityNotificationKind.StartedGame, "test", "", "", "", "", null, null, "", "", ""),
                    saved.Value, true, () => TestCurrent(request.SessionGeneration, now, saved.Revision, saved.Value));
            }
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(1));
            var result = await _sink!.TryPresentDetailedAsync(notice, deadline.Token).ConfigureAwait(false);
            return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, submitted = result.Submitted,
                reason = result.Reason }, preserveRequestAccountContext: false), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch { return new(BridgeEnvelope.ErrorResponse(request, new("playerActivity.test_unavailable", "Test reminder unavailable.")), []); }
    }
    private bool EnvironmentAllows(PlayerActivityPreferences settings, bool test = false) =>
        EnvironmentAllows(settings, _environment(), test);
    private static bool EnvironmentAllows(PlayerActivityPreferences settings, PlayerActivityEnvironment env, bool test = false) =>
        env.Known && (test || !settings.BackgroundOnly || env.AppBackground) &&
        !(settings.ReduceInGame && env.GameRunning && env.OverlayRunning);
    private bool TestCurrent(long generation, long started, string revision, PlayerActivityPreferences settings)
    {
        try { var saved = _store.Read(); return !_disposed && generation == _generation() &&
            saved.Revision == revision && !saved.DoNotDisturb && EnvironmentAllows(settings, true) &&
            Stopwatch.GetElapsedTime(started) < TimeSpan.FromSeconds(30); }
        catch { return false; }
    }
    public void Reset() { lock (_gate) ResetLocked(); }
    private NotificationPolicySnapshot? Policies() => _policyOwner?.Invoke() is {} owner ? _policies.Read(owner) : null;
    private bool OrganizationAllows(NotificationPolicySnapshot policies, string key) => NotificationOrganizationPolicy.Allows(
        policies.Rule(key), NotificationEventKind.PlayerOnline, _time.GetUtcNow(), NotificationOrganizationPolicy.LocalZone(_time));
    private Func<bool> OrganizationLease(string memberKey, int scope)
    {
        if ((scope & 2) == 0 || _policyOwner?.Invoke() is not { } owner) return () => true;
        var saved = _policies.Read(owner);
        var keys = _sources.Values.Where(o => o.Source == "organization" && o.IsCurrent())
            .SelectMany(o => o.Members.Where(m => m.MemberKey == memberKey).SelectMany(m => m.PolicySources ?? []))
            .Distinct().Where(key => OrganizationAllows(saved, key)).ToArray();
        var at = _time.GetUtcNow(); var zone = NotificationOrganizationPolicy.LocalZone(_time);
        return () => keys.All(key => NotificationOrganizationPolicy.Current(_policies, owner, key, NotificationEventKind.PlayerOnline,
            saved.SuppressionRevision(key), at, zone, _time));
    }
    private void ResetLocked() { _epoch++; ClearOfflineLocked(); _observedGeneration = null; _unknownRetry?.Cancel(); _unknownRetry = null; _sources.Clear(); _deferred.Clear(); _held.Clear(); _recentCards.Clear(); _lastFleetGroup.Clear(); _fleetSeenAt.Clear(); _fleetOnlyLast.Clear(); _fleetRebaseline.Clear(); _tracker = new(); _scope = null; _revision = null; _policyRevision = -1; _unknownEnvironmentAt = null; }
    // Retire account observations and their native submissions, not the device
    // settings/test module: those local controls remain usable without a login.
    internal Task RetireAccountActivityAsync()
    {
        lock (_gate) { _accountRetired = true; ResetLocked(); }
        return _accountRetirement.Close();
    }
    public void Dispose()
    {
        lock (_gate) { _disposed = true; _accountRetired = true; ResetLocked(); }
        _ = _accountRetirement.Close();
        _preferences.Dispose();
    }
}
