using System.Net.WebSockets;

internal static partial class OrganizationActivitiesBridgeTests
{
    // A method, like NativeNoticeReadCases, so the list never depends on the
    // initialization order of static fields across partial files.
    private static IEnumerable<(string Name, Func<Task> Test)> ReadCoalesceCases()
    {
        yield return (nameof(ConcurrentFirstReadsShareOneProbeAsync), ConcurrentFirstReadsShareOneProbeAsync);
        yield return (nameof(FreshPageReadSkipsConnectionInvalidationAsync), FreshPageReadSkipsConnectionInvalidationAsync);
        yield return (nameof(ReadBudgetReportsTimeFromOldestSlotAsync), ReadBudgetReportsTimeFromOldestSlotAsync);
    }

    private static async Task ReadBudgetReportsTimeFromOldestSlotAsync()
    {
        using var fixture = new Fixture();
        var sent = 0;
        fixture.Wire.Reply = _ => { sent++; return Response(Activities(true)); };
        var scopeRef = await fixture.OpenAsync();
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        var replaced = await fixture.OpenAsync();
        Check(replaced != scopeRef, "each registration keeps its own lease");
        Check(sent == 1, "registering the same target spends no read slot");
        fixture.ActivityClock.Advance(TimeSpan.FromSeconds(10));
        var page = new { schemaVersion = 1, scopeRef = replaced };
        Ok(await fixture.DispatchAsync(Read, page));
        fixture.ActivityClock.Advance(TimeSpan.FromMilliseconds(27500));
        var refused = await fixture.DispatchAsync(Read, page);
        Error(refused, "activities.readBudgetExceeded");
        Check(refused.Payload.GetProperty("retryAfterSeconds").GetInt32() == 23 && sent == 2,
            "the refusal rounds up the time to the oldest slot without sending a read");
        fixture.ActivityClock.Advance(TimeSpan.FromMilliseconds(22500));
        Ok(await fixture.DispatchAsync(Read, page));
        Check(sent == 3, "the oldest slot expires exactly at 60 seconds");
    }

    private static async Task ConcurrentFirstReadsShareOneProbeAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.OpenAsync();
        var sent = 0;
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Wire.Send = (_, _) =>
        {
            Interlocked.Increment(ref sent);
            entered.TrySetResult();
            return release.Task;
        };
        var page = new { schemaVersion = 1, scopeRef };
        var first = fixture.DispatchAsync(Read, page);
        await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
        var second = fixture.DispatchAsync(Read, page);
        release.SetResult(Response(Activities(true)));
        Ok(await first.WaitAsync(TimeSpan.FromSeconds(5)));
        Ok(await second.WaitAsync(TimeSpan.FromSeconds(5)));
        Check(sent == 1, "a read of the same pending scope waits for the probe instead of being refused");

        // Only the shared probe took a slot: one more page read still fits this minute.
        fixture.Wire.Send = (_, _) => { Interlocked.Increment(ref sent); return Task.FromResult(Response(Activities(true))); };
        Ok(await fixture.DispatchAsync(Read, page));
        Check(sent == 2, "the joined read spent no read slot");
    }

    private static async Task FreshPageReadSkipsConnectionInvalidationAsync()
    {
        using var relay = new ActivityHandshakeFixture();
        var fixture = relay.HostFixture;
        var invalidations = 0;
        var connectionChanges = 0;
        fixture.Runtime.EventReady += frame =>
        {
            if (frame.Name == Invalidation) Interlocked.Increment(ref invalidations);
            if (frame.Name == ConnectionChanged) Interlocked.Increment(ref connectionChanges);
        };
        var scopeRef = await fixture.AttachAsync();
        fixture.Wire.Reply = _ => Response(Activities(true));
        // A page read right before the connection comes up is already current.
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        using var first = await relay.ConnectAsync();
        await relay.HandshakeAsync(first, "ready");
        await relay.ReadConnectedAsync();
        await WaitUntilAsync(() => Volatile.Read(ref connectionChanges) == 1, relay.Token);
        Check(invalidations == 0, "a connection within 10 seconds of a page read sends no invalidation");

        // Past the window the next connection invalidates as before.
        fixture.ActivityClock.Advance(TimeSpan.FromSeconds(11));
        await first.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", relay.Token);
        using var second = await relay.ConnectAsync();
        await relay.HandshakeAsync(second, "resumed");
        await relay.ReadConnectedAsync();
        await WaitUntilAsync(() => Volatile.Read(ref invalidations) == 1, relay.Token);
        Check(connectionChanges == 2, "every connection still reports its change");
    }

    private static async Task WaitUntilAsync(Func<bool> done, CancellationToken token)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(5));
        while (!done()) await Task.Delay(10, deadline.Token);
    }
}
