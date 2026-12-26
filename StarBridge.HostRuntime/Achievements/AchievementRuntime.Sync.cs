using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private static bool NetworkFailure(Exception error) =>
        error is not (Auth.ScmApiRateLimitException or Auth.ScmApiProtocolException) && (error is
        HttpRequestException { StatusCode: null } or System.Net.Sockets.SocketException or
        TimeoutException or OperationCanceledException or EndOfStreamException ||
        error is IOException { InnerException: System.Net.Sockets.SocketException });

    // Remember only this session's transport failures, without changing disk formats.
    private void TrackNetwork(string key, object retry, Exception error, bool cleaning)
    {
        if (!cleaning && NetworkFailure(error)) _networkBackoffs[key] = retry;
        else _networkBackoffs.Remove(key);
    }
    private bool Expedite(string key, object? retry) =>
        _recovering && retry is not null && retry.Equals(_networkBackoffs.GetValueOrDefault(key));

    private sealed record UploadRetry(int Failures, long NextAttempt, bool Network = false);
    private UploadRetry? _firstRetry, _hangarRetry;
    private int _startFamily;
    private UploadRetry RetryUpload(UploadRetry? previous, Exception error)
    {
        var failures = Math.Min(5, (previous?.Failures ?? 0) + 1);
        return new(failures, _time.GetUtcNow().AddSeconds(
            AchievementObservationRetry.DelaySeconds(error, failures)).UtcTicks, NetworkFailure(error));
    }

    private async Task<T> AwaitTransportAsync<T>(Task<T> transport, CancellationToken token)
    {
        try
        {
            return await transport.WaitAsync(token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (_disposed)
        {
            // Only retirement must drain the physical request. Preserve the original cancellation.
            await ((Task)transport).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            throw;
        }
    }

    private async Task SyncAsync(BridgeAccountContext owner, long generation, FirstEntryObservation? pending,
        Published? published, Func<bool> current, CancellationToken token)
    {
        using var round = new CancellationTokenSource(TimeSpan.FromSeconds(32), _time);
        using var active = CancellationTokenSource.CreateLinkedTokenSource(token, round.Token);
        Volatile.Write(ref _active, active);
        try
        {
            bool Current() => current() && !active.IsCancellationRequested;
            if (!Current()) return;
            // The empty accumulator is never itself a successful read.
            var snapshot = published?.Snapshot ?? new AchievementSnapshot(1, []);
            var complete = false;
            using (var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8), _time))
            using (var request = CancellationTokenSource.CreateLinkedTokenSource(active.Token, timeout.Token))
            {
                try
                {
                    var read = await AwaitTransportAsync(
                        _remote.ReadAchievementsAsync(owner, generation, request.Token), request.Token).ConfigureAwait(false);
                    request.Token.ThrowIfCancellationRequested();
                    if (!Current()) return;
                    read.Validate();
                    snapshot = snapshot.MergeConfirmed(read, completeRead: true);
                    complete = true;
                    IdentityGateJournal.Changed("achievement-read", "code=ok");
                    _reconcileCelebrations?.Invoke(owner, read, Current);
                }
                catch (Exception error) when (!token.IsCancellationRequested)
                {
                    // Keep read failures separate from independent POST receipts.
                    if (!complete && Current())
                        IdentityGateJournal.Changed("achievement-read", $"code={IdentityGateJournal.Type(error)}");
                }
            }

            AchievementSnapshot? last = null;
            void Publish(AchievementSnapshot value)
            {
                if (!Current()) return;
                last = snapshot = value;
                var previous = ReadPublished((owner, generation));
                var merged = previous?.Snapshot.MergeConfirmed(value, completeRead: complete) ?? value;
                if (!Current()) return;
                var next = new Published(owner, generation, merged, _time.GetUtcNow(), RefreshFailed: !complete);
                Volatile.Write(ref _published, next);
                _confirmed?.Invoke(owner, merged, Current);
                if (Current() && (previous is null || previous.RefreshFailed != next.RefreshFailed || previous.FromCache ||
                    previous.Snapshot.CompletedContracts != merged.CompletedContracts ||
                    previous.Snapshot.EarnedAt.Count != merged.EarnedAt.Count ||
                    merged.EarnedAt.Any(p => !previous.Snapshot.EarnedAt.TryGetValue(p.Key, out var at) || at != p.Value) ||
                    !SameProgress(previous.Snapshot.Progress, merged.Progress))) _changed(generation);
            }

            // Serial uploads preserve receipt ordering. A round can afford the GET and three
            // full timeouts. Rotate even after a cancelled round, including both pickup kinds.
            Func<CancellationToken, Task<AchievementSnapshot>>[] uploads =
            [
                ct => UpdateFirstAsync(owner, generation, pending, snapshot, Current, ct, Publish),
                ct => UpdateCitiesAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateContractsAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateHangarAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateCrashAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateEscapeAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateFirstDeathAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateLastDrinkAsync(owner, generation, snapshot, Current, ct, Publish),
                ct => UpdateCollectionAsync(owner, generation, snapshot, Current, ct, Publish, CollectionObservation.Pearl),
                ct => UpdateCollectionAsync(owner, generation, snapshot, Current, ct, Publish, CollectionObservation.Guns),
                ct => UpdateItemsAsync(owner, generation, snapshot, Current, ct, Publish)
            ];
            var start = _startFamily;
            _startFamily = (start + 1) % uploads.Length;
            var interrupted = false;
            for (var i = 0; i < uploads.Length && Current(); i++)
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8), _time);
                using var request = CancellationTokenSource.CreateLinkedTokenSource(active.Token, timeout.Token);
                try { snapshot = await uploads[(start + i) % uploads.Length](request.Token).ConfigureAwait(false); }
                catch (Exception) when (!token.IsCancellationRequested) { interrupted = true; }
            }
            token.ThrowIfCancellationRequested();
            if (!current()) return;
            if (active.IsCancellationRequested) { Interlocked.Exchange(ref _nextAttempt, 0); return; }
            if (complete && last is null) Publish(snapshot);
            if (!complete && last is null && published is { RefreshFailed: false } && Current())
            {
                Interlocked.CompareExchange(ref _published, published with { RefreshFailed = true, Revision = Interlocked.Increment(ref _revision) }, published);
                _changed(generation);
            }
            if (!Current()) return;
            if (complete) _failures = 0;
            var seconds = complete ? 300 : Math.Min(30, 1 << Math.Min(++_failures, 5));
            if (interrupted) seconds = Math.Min(seconds, 4);
            var nextAttempt = _time.GetUtcNow().AddSeconds(seconds).UtcTicks;
            foreach (var deadline in new long?[] { _firstRetry?.NextAttempt, _hangarRetry?.NextAttempt,
                NextContractAttempt(owner, snapshot, Current), NextCrashAttempt(owner), NextEscapeAttempt(owner),
                NextFirstDeathAttempt(owner), NextLastDrinkAttempt(owner), NextCollectionAttempt(owner), NextItemsAttempt(owner), NextCityAttempt(owner) })
                if (deadline is long at) nextAttempt = Math.Min(nextAttempt, at);
            Interlocked.Exchange(ref _nextAttempt, nextAttempt);
        }
        finally { Interlocked.CompareExchange(ref _active, null, active); }
    }

    private async Task<AchievementSnapshot> UpdateFirstAsync(BridgeAccountContext owner, long generation,
        FirstEntryObservation? pending, AchievementSnapshot snapshot, Func<bool> current,
        CancellationToken token, Action<AchievementSnapshot> publish)
    {
        if (pending is null) { _firstRetry = null; return snapshot; }
        const string id = FirstEntryAchievementPolicy.Id;
        try
        {
            if (!snapshot.EarnedAt.ContainsKey(id))
            {
                if (_firstRetry?.NextAttempt > _time.GetUtcNow().UtcTicks && !(_recovering && _firstRetry.Network)) return snapshot;
                var receipt = await AwaitTransportAsync(
                    _remote.ObserveFirstEntryAsync(owner, generation, pending, token), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                if (!current()) return snapshot;
                receipt.Snapshot.Validate();
                if (!receipt.EarnedAt.ContainsKey(id)) throw new InvalidDataException();
                snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
                if (receipt.NewlyEarned && current()) _earned?.Invoke(generation, snapshot.EarnedAt[id]);
                publish(snapshot);
            }
            _lease!.Save(null, current);
            _firstRetry = null;
        }
        catch (Exception error) when (current()) { _firstRetry = RetryUpload(_firstRetry, error); }
        return snapshot;
    }
}
