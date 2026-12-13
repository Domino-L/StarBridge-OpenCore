using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

// Owns the activity subscription. The watcher still owns all list and wait requests.
internal sealed class OfficialFleetConnectedActivity(
    OfficialFleetConnectedWatcher watcher,
    Func<Action<OfficialFleetConnectedSnapshot?>, IDisposable> subscribe,
    Func<(OfficialFleetConnectedTarget Viewer, string Source)?> desired,
    Func<OfficialFleetConnectedTarget, string, long[], CancellationToken, Action,
        Task<IReadOnlyDictionary<long, OfficialFleetMemberIdentityObservation>>> read,
    Action<OfficialFleetConnectedTarget, PlayerActivitySourceSnapshot> publish,
    TimeProvider clock, TimeProvider? identityClock = null) : IDisposable
{
    private static readonly TimeSpan IdentityReadInterval = TimeSpan.FromMinutes(5);
    private const int MaximumIdentityBatch = 100;
    private readonly object _gate = new();
    private readonly Dictionary<string, FleetIdentities> _fleets = new(StringComparer.Ordinal);
    private readonly Dictionary<(BridgeAccountContext Owner, string Source), long> _lastReads = [];
    private OfficialFleetConnectedTarget? _login;
    private Subscription? _active;
    private bool _disposed;
    private long _conditionsVersion;
    private readonly TimeProvider _identityClock = identityClock ?? clock;

    private sealed class FleetIdentities
    {
        internal readonly Dictionary<long, CachedIdentity> Resolved = [];
        internal readonly Dictionary<long, long> Revocations = [];
    }

    private sealed record CachedIdentity(OfficialFleetMemberIdentityObservation Observation, long ReceivedAt, TimeSpan Lifetime)
    {
        internal OfficialFleetMemberIdentity Identity => Observation.Identity;
        internal bool Invalidated { get; set; }
    }

    private sealed class Subscription(OfficialFleetConnectedTarget viewer, string source, FleetIdentities identities)
    {
        internal readonly OfficialFleetConnectedTarget Viewer = viewer;
        internal readonly string Source = source;
        internal readonly FleetIdentities Identities = identities;
        internal IDisposable? Registration;
        internal readonly CancellationTokenSource Lifetime = new();
        internal Task Processing = Task.CompletedTask;
        internal Run? Current;
    }

    private sealed class Run(OfficialFleetConnectedSnapshot snapshot)
    {
        internal OfficialFleetConnectedSnapshot Snapshot = snapshot;
        internal ITimer? Expiry;
        internal HashSet<long> Projected = [];
        internal Dictionary<long, string>? PreviousConnected;
    }

    internal void Refresh()
    {
        var conditions = Interlocked.Read(ref _conditionsVersion);
        var target = desired();
        Subscription? retired, lease = null;
        lock (_gate)
        {
            if (_disposed || conditions != _conditionsVersion || (target is { } current && _active is { } active &&
                (active.Viewer, active.Source) == current)) return;
            retired = DetachLocked();
            if (target is { } next)
            {
                if (_login != next.Viewer) ResetLoginLocked(next.Viewer);
                lease = new Subscription(next.Viewer, next.Source, IdentitiesLocked(next.Source));
                _active = lease;
            }
        }
        // R1 P3-1: subscribe and unsubscribe outside the gate (unsubscribing cancels a request in
        // flight). The old consumer is gone before the replacement subscribes.
        Retire(retired);
        if (lease is null) return;
        var registration = subscribe(snapshot => Receive(lease, snapshot));
        bool keep;
        lock (_gate)
        {
            keep = !_disposed && _active == lease;
            if (keep) lease.Registration = registration;
        }
        // Replaced or stopped while subscribing: Retire found no registration, so drop it here.
        if (!keep) registration.Dispose();
    }

    internal void RecheckPreferences()
    {
        Interlocked.Increment(ref _conditionsVersion);
        if (desired() is null) Stop();
        watcher.Wake();
    }

    internal void MembershipObserved(OfficialFleetConnectedTarget viewer, string? source)
    {
        Subscription? retired = null;
        lock (_gate)
            if (_active is { } active && active.Viewer == viewer && active.Source != source)
            {
                Interlocked.Increment(ref _conditionsVersion);
                retired = DetachLocked();
            }
        Retire(retired);
        watcher.Wake();
    }

    internal void AccountChanged()
    {
        Subscription? retired;
        lock (_gate)
        {
            Interlocked.Increment(ref _conditionsVersion);
            retired = DetachLocked();
            ResetLoginLocked(null);
        }
        Retire(retired);
        watcher.Wake();
    }

    internal void Remember(OfficialFleetConnectedTarget viewer, string source,
        IEnumerable<OfficialFleetMemberIdentityObservation> observations) =>
        Remember(viewer, source, cache => StoreLocked(cache, observations));

    internal void RememberRestrictions(OfficialFleetConnectedTarget viewer, string source,
        IEnumerable<OfficialFleetMemberIdentity> identities) =>
        Remember(viewer, source, cache =>
        {
            var changed = false;
            // A legacy restriction revokes the mapping without supplying a server observation time.
            foreach (var identity in identities)
                if (!identity.HasBusinessIdentity)
                    changed |= RevokeLocked(cache, identity.MemberId);
            return changed;
        });

    private void Remember(OfficialFleetConnectedTarget viewer, string source, Func<FleetIdentities, bool> store)
    {
        lock (_gate)
        {
            if (_disposed || (_login is not null && _login != viewer)) return;
            _login ??= viewer;
            if (store(IdentitiesLocked(source)) &&
                _active is { Current: { } run } lease && lease.Viewer == viewer && lease.Source == source)
                EnqueueLocked(lease, run, readMissing: false);
        }
    }

    private static bool RevokeLocked(FleetIdentities cache, long id)
    {
        cache.Revocations[id] = cache.Revocations.GetValueOrDefault(id) + 1;
        if (cache.Resolved.GetValueOrDefault(id) is not { Identity.HasBusinessIdentity: true } prior)
            return false;
        prior.Invalidated = true;
        return true;
    }

    private bool StoreLocked(FleetIdentities cache, IEnumerable<OfficialFleetMemberIdentityObservation> observations,
        IReadOnlyDictionary<long, long>? readRevocations = null)
    {
        var changed = false;
        var now = _identityClock.GetUtcNow();
        var receivedAt = clock.GetTimestamp();
        foreach (var observation in observations)
        {
            var id = observation.Identity.MemberId;
            var authorized = observation.Identity.HasBusinessIdentity;
            if (authorized)
            {
                // Page reads do not carry an activity request's generation. Once revoked, only
                // an activity read started in the current generation can restore this member.
                var generation = cache.Revocations.GetValueOrDefault(id);
                if (readRevocations is null ? generation != 0 :
                    !readRevocations.TryGetValue(id, out var started) || started != generation) continue;
            }
            else
            {
                changed |= RevokeLocked(cache, id);
            }

            var prior = cache.Resolved.GetValueOrDefault(id);
            var previous = Projectable(prior);
            // Keep the server observation as the watermark even after its entry is invalidated.
            var priorObservedAt = prior?.Observation.IdentityObservedAtUtc;
            if (prior is not null && (prior.Observation == observation || priorObservedAt > observation.IdentityObservedAtUtc ||
                priorObservedAt == observation.IdentityObservedAtUtc &&
                (prior.Invalidated || !prior.Identity.HasBusinessIdentity) && authorized)) continue;
            var deadlineStart = now > observation.IdentityObservedAtUtc ? now : observation.IdentityObservedAtUtc;
            var entry = new CachedIdentity(observation, receivedAt, observation.IdentityValidUntilUtc - deadlineStart);
            cache.Resolved[id] = entry;
            changed |= previous != Projectable(entry);
        }
        return changed;

        OfficialFleetMemberIdentity? Projectable(CachedIdentity? value) =>
            value is not null && IsFresh(value, now) && value.Identity.HasBusinessIdentity ? value.Identity : null;
    }

    private TimeSpan Remaining(CachedIdentity entry, DateTimeOffset now)
    {
        var wire = entry.Observation.IdentityValidUntilUtc - now;
        var elapsed = entry.Lifetime - clock.GetElapsedTime(entry.ReceivedAt);
        return wire < elapsed ? wire : elapsed;
    }

    private bool IsFresh(CachedIdentity entry, DateTimeOffset now)
    {
        if (Remaining(entry, now) <= TimeSpan.Zero) entry.Invalidated = true;
        return !entry.Invalidated && !OfficialFleetServerClock.IsFuture(entry.Observation.IdentityObservedAtUtc, now);
    }

    internal bool Owns(OfficialFleetConnectedTarget viewer, string source)
    {
        lock (_gate)
            return !watcher.Unsupported && _active is { Current: not null } active &&
                active.Viewer == viewer && active.Source == source;
    }

    internal Task ProjectionWork { get { lock (_gate) return _active?.Processing ?? Task.CompletedTask; } }

    private void Receive(Subscription lease, OfficialFleetConnectedSnapshot? snapshot)
    {
        if (snapshot is not null && (snapshot.Owner != lease.Viewer.Owner ||
            snapshot.Generation != lease.Viewer.Generation || snapshot.SourceRef != lease.Source ||
            desired() != (lease.Viewer, lease.Source))) return;
        lock (_gate)
        {
            if (_active != lease) return;
            if (snapshot is null)
            {
                lease.Current?.Expiry?.Dispose();
                lease.Current = null;
                return;
            }
            var run = lease.Current ??= new Run(snapshot);
            run.Snapshot = snapshot;
            EnqueueLocked(lease, run, readMissing: true);
        }
    }

    private void EnqueueLocked(Subscription lease, Run run, bool readMissing)
    {
        var snapshot = run.Snapshot;
        var token = lease.Lifetime.Token;
        // Serialize snapshot projection without blocking the watcher's wait/list loop.
        lease.Processing = lease.Processing.ContinueWith(_ => ProjectAsync(lease, run, snapshot, readMissing, token),
            CancellationToken.None, TaskContinuationOptions.None, TaskScheduler.Default).Unwrap();
    }

    private async Task ProjectAsync(Subscription lease, Run run, OfficialFleetConnectedSnapshot snapshot,
        bool readMissing, CancellationToken token)
    {
        bool Current()
        {
            if (token.IsCancellationRequested || watcher.Unsupported || desired() != (lease.Viewer, lease.Source)) return false;
            lock (_gate) return _active == lease && lease.Current == run;
        }
        void RequireCurrent()
        {
            if (!Current()) throw new OperationCanceledException();
        }

        try
        {
            if (!Current()) return;
            var present = snapshot.Members.ToDictionary(member => member.MemberId, member => member.Presence);
            var cache = lease.Identities;
            Dictionary<long, long> readRevocations = [];
            var budget = (lease.Viewer.Owner, lease.Source);
            lock (_gate)
            {
                if (_active != lease || lease.Current != run) return;
                if (readMissing && (!_lastReads.TryGetValue(budget, out var last) || clock.GetElapsedTime(last) >= IdentityReadInterval))
                {
                    var now = _identityClock.GetUtcNow();
                    readRevocations = present.Keys
                        .Where(id => cache.Resolved.GetValueOrDefault(id) is not { } observation || !IsFresh(observation, now))
                        .Take(MaximumIdentityBatch).ToDictionary(id => id, id => cache.Revocations.GetValueOrDefault(id));
                    if (readRevocations.Count != 0) _lastReads[budget] = clock.GetTimestamp();
                }
            }
            if (readRevocations.Count != 0)
            {
                RequireCurrent();
                try
                {
                    var result = await read(lease.Viewer, lease.Source, readRevocations.Keys.ToArray(), token, RequireCurrent)
                        .ConfigureAwait(false);
                    lock (_gate)
                        if (_active == lease && lease.Current == run) StoreLocked(cache, result.Values, readRevocations);
                }
                catch when (!token.IsCancellationRequested)
                {
                    // Failed reads leave unresolved IDs eligible after the same request budget.
                }
            }
            if (!Current()) return;

            var previous = run.PreviousConnected;
            var policy = NotificationPolicyStore.OfficialFleet(lease.Source);
            Dictionary<long, CachedIdentity> mapped = [];
            lock (_gate)
            {
                if (_active != lease || lease.Current != run) return;
                var now = _identityClock.GetUtcNow();
                foreach (var id in present.Keys.Concat(run.Projected).Distinct())
                    if (cache.Resolved.GetValueOrDefault(id) is { Identity.HasBusinessIdentity: true } observation &&
                        IsFresh(observation, now))
                    {
                        mapped.Add(id, observation);
                        if (mapped.Count == 10000) break;
                    }
                run.Expiry?.Dispose();
                var due = mapped.Count == 0 ? TimeSpan.Zero : mapped.Values.Min(value => Remaining(value, now));
                run.Expiry = mapped.Count == 0 ? null : clock.CreateTimer(_ =>
                {
                    lock (_gate)
                        if (_active == lease && lease.Current == run) EnqueueLocked(lease, run, readMissing: false);
                }, null, due > TimeSpan.Zero ? due : TimeSpan.Zero, Timeout.InfiniteTimeSpan);
            }

            bool ProjectionCurrent()
            {
                if (!Current()) return false;
                lock (_gate)
                {
                    var now = _identityClock.GetUtcNow();
                    return _active == lease && lease.Current == run && mapped.All(pair =>
                        !pair.Value.Invalidated && cache.Resolved.GetValueOrDefault(pair.Key) is { } current &&
                        current.Identity == pair.Value.Identity && IsFresh(current, now));
                }
            }

            void Publish(IReadOnlyDictionary<long, string> states, bool baseline = false)
            {
                if (!ProjectionCurrent()) return;
                var members = mapped.Values.Select(value => value.Identity).Select(identity => new PlayerActivitySourceMember(
                    identity.BusinessSubjectId!, identity.Callsign!, "",
                    states.GetValueOrDefault(identity.MemberId, "offline"), true, identity.AvatarImageData, [policy])).ToArray();
                publish(lease.Viewer, new("officialFleet", true, members, ProjectionCurrent)
                {
                    ConnectedFleet = true,
                    EstablishFleetBaseline = baseline
                });
            }

            // An ID appearing for the first time after baseline was offline in the
            // preceding complete snapshot. Give the tracker that state before the edge.
            if (previous is not null && mapped.Keys.Any(id => !run.Projected.Contains(id)))
                Publish(previous);
            Publish(present, previous is null);
            run.Projected = mapped.Keys.ToHashSet();
            run.PreviousConnected = present;
        }
        catch { /* Optional activity cannot break the watch loop. */ }
    }

    private FleetIdentities IdentitiesLocked(string source)
    {
        if (!_fleets.TryGetValue(source, out var identities)) _fleets.Add(source, identities = new());
        return identities;
    }

    private void ResetLoginLocked(OfficialFleetConnectedTarget? viewer)
    {
        _login = viewer;
        _fleets.Clear();
    }

    private Subscription? DetachLocked()
    {
        var retired = _active;
        _active = null;
        retired?.Current?.Expiry?.Dispose();
        return retired;
    }

    private void Retire(Subscription? lease)
    {
        if (lease is null) return;
        IDisposable? registration;
        lock (_gate) { registration = lease.Registration; lease.Registration = null; }
        registration?.Dispose();
        lease.Lifetime.Cancel();
        _ = lease.Processing.ContinueWith(_ => lease.Lifetime.Dispose(), TaskScheduler.Default);
    }

    private void Stop()
    {
        Subscription? retired;
        lock (_gate) retired = DetachLocked();
        Retire(retired);
    }

    public void Dispose()
    {
        Subscription? retired;
        lock (_gate)
        {
            _disposed = true;
            retired = DetachLocked();
            ResetLoginLocked(null);
            _lastReads.Clear();
        }
        Retire(retired);
    }
}
