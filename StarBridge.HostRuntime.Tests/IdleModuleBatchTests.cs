using StarBridge.HostRuntime.Overlay;
using StarBridge.NativeBridge;

internal static class IdleModuleBatchTests
{
    private static readonly BridgeAccountContext Owner = new("test", "fixture.invalid", "idle-module");
    internal static Task RepeatedDenialIsBounded() => RejectedReadsAreBounded(false);
    internal static Task RepeatedInvalidDataIsBounded() => RejectedReadsAreBounded(true);

    private static async Task RejectedReadsAreBounded(bool invalidData)
    {
        var reader = new RejectingReader(invalidData);
        using var source = new OverlayCommunitySource(() => (Owner, 1), reader, false);
        source.SetModuleMode(() => true);
        source.ObserveWorkspace(Owner, 1, 1, DateTimeOffset.UtcNow, new("A", "Fixture", []));
        var receipt = source.ReadModuleSource(Owner, 1, "A")
            ?? throw new InvalidOperationException("Fixture must start with authorized A content");
        using var stop = new CancellationTokenSource();
        var batch = source.RefreshModuleSourcesAsync(Owner, 1, ["A", "B"], stop.Token);
        try
        {
            await reader.Entered.Task.WaitAsync(TimeSpan.FromSeconds(2));
            await CelebrationTestClock.Until(() => !source.IsModuleSourceCurrent(Owner, 1, receipt));
            if (source.ReadModuleSource(Owner, 1, "A") is not null)
                throw new InvalidOperationException("A rejection must revoke visible content immediately, while B is pending");
            var before = Volatile.Read(ref reader.ReadsA);
            // In a fixed 700 ms window, the former 250 ms cadence allows at
            // most three retries, including one already due at the boundary.
            await Task.Delay(700);
            var reads = Volatile.Read(ref reader.ReadsA) - before;
            if (reads > 3)
                throw new InvalidOperationException($"Rejected A must read at most 3 times in 700 ms while B is pending; actual {reads}");
            if (batch.IsCompleted || Volatile.Read(ref reader.ReadsB) != 1)
                throw new InvalidOperationException("B must stay in its single pending read throughout the observation window");
        }
        finally
        {
            stop.Cancel();
            try { await batch.WaitAsync(TimeSpan.FromSeconds(2)); }
            catch (OperationCanceledException) { }
        }
        var rejectedReads = Volatile.Read(ref reader.ReadsA);
        reader.RejectA = false;
        reader.BlockB = false;
        await source.RefreshModuleSourcesAsync(Owner, 1, ["A", "B"], default).WaitAsync(TimeSpan.FromSeconds(2));
        if (Volatile.Read(ref reader.ReadsA) != rejectedReads + 1 || source.ReadModuleSource(Owner, 1, "A") is null)
            throw new InvalidOperationException("A fresh directory confirmation must allow a new authorized A session immediately");
    }

    private sealed class RejectingReader(bool invalidData) : IOverlayCommunityReader
    {
        internal int ReadsA, ReadsB;
        internal bool RejectA = true, BlockB = true;
        internal readonly TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<IReadOnlyList<OverlayCommunityTarget>> ReadTargetsAsync(BridgeAccountContext owner, CancellationToken token) =>
            Task.FromResult<IReadOnlyList<OverlayCommunityTarget>>([new("A", "A", "A"), new("B", "B", "B")]);
        public async Task<InformationOverlayCommunityContent> ReadContentAsync(BridgeAccountContext owner, OverlayCommunityTarget target, CancellationToken token)
        {
            if (target.Code == "B")
            {
                Interlocked.Increment(ref ReadsB);
                Entered.TrySetResult();
                if (BlockB) await Task.Delay(Timeout.Infinite, token);
                return new(target.Code, "Fixture", []);
            }
            Interlocked.Increment(ref ReadsA);
            // Yield so even the broken zero-delay scheduler can be cancelled.
            await Task.Delay(1, token);
            if (!RejectA) return new(target.Code, "Fixture", []);
            if (invalidData) return new("wrong-source", "Fixture", []);
            throw new HttpRequestException("Fixture denied", null, System.Net.HttpStatusCode.Forbidden);
        }
    }

    internal static async Task PendingBatchDoesNotPoll()
    {
        var ownerReads = 0;
        var reader = new Reader();
        using var source = new OverlayCommunitySource(() => { Interlocked.Increment(ref ownerReads); return (Owner, 1); }, reader, false);
        using var stop = new CancellationTokenSource();
        var batch = source.RefreshModuleSourcesAsync(Owner, 1, ["A", "B"], stop.Token);
        try
        {
            await reader.Entered.Task.WaitAsync(TimeSpan.FromSeconds(2));
            await Task.Delay(50); // Let the already completed A continuation settle.
            var before = Volatile.Read(ref ownerReads);
            await Task.Delay(700);
            if (Volatile.Read(ref ownerReads) != before)
                throw new InvalidOperationException("Pending module batch must wait for completion or the next source deadline, without 250 ms scope polls");
            stop.Cancel();
            try { await batch.WaitAsync(TimeSpan.FromMilliseconds(100)); }
            catch (OperationCanceledException) { }
            if (!batch.IsCompleted) throw new InvalidOperationException("Cancellation must wake a pending batch promptly");
        }
        finally
        {
            stop.Cancel();
            try { await batch; } catch (OperationCanceledException) { }
        }
    }

    private sealed class Reader : IOverlayCommunityReader
    {
        internal readonly TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<IReadOnlyList<OverlayCommunityTarget>> ReadTargetsAsync(BridgeAccountContext owner, CancellationToken token) =>
            Task.FromResult<IReadOnlyList<OverlayCommunityTarget>>([new("A", "A", "A"), new("B", "B", "B")]);
        public async Task<InformationOverlayCommunityContent> ReadContentAsync(BridgeAccountContext owner, OverlayCommunityTarget target, CancellationToken token)
        {
            if (target.Code == "B")
            {
                Entered.TrySetResult();
                await Task.Delay(Timeout.Infinite, token);
            }
            return new(target.Code, target.Name, []);
        }
    }
}
