using StarBridge.HostRuntime.OfficialFleet;

internal static partial class OfficialFleetConnectedTests
{
    private sealed class ListRetryFixture : IDisposable
    {
        internal readonly Clock Time = new();
        internal readonly FakeTransport Wire = new();
        internal readonly List<OfficialFleetConnectedSnapshot?> Published = [];
        internal readonly OfficialFleetConnectedWatcher Watcher;
        internal OfficialFleetConnectedTarget? Viewer = new(OwnerA, 1);
        internal string Source = "officialFleet:7";
        internal IDisposable Consumer;

        internal ListRetryFixture()
        {
            Watcher = new(() => true, () => Viewer, _ => Source, Wire, Published.Add, Time, start: false);
            Consumer = Watcher.Subscribe(_ => { });
        }

        internal void Respond(long version) => Wire.List = () =>
            new(OfficialFleetConnectedStatus.Accepted, 200, List: new(Source, version, []));

        internal async Task FailAfterActivity()
        {
            Respond(102);
            await Watcher.PollOnceAsync();
            Wire.Activity = _ => new(OfficialFleetConnectedStatus.Accepted, 200, Version: 101);
            Wire.List = () => new(OfficialFleetConnectedStatus.Failed, 503);
            await Watcher.PollOnceAsync();
            Check(Wire.Calls.SequenceEqual(["LIST", "ACTIVITY after=102 wait=25", "LIST"]) &&
                Watcher.ClientSnapshot is null && Published.Count == 1, "ahead cursor sees a change but list fails");
        }

        internal async Task AdvanceToRetry(int seconds)
        {
            var count = Wire.Calls.Count;
            Check(Watcher.CurrentBackoff == TimeSpan.FromSeconds(seconds), $"expected {seconds}s list backoff");
            Time.Now += TimeSpan.FromSeconds(seconds) - TimeSpan.FromTicks(1);
            await Watcher.PollOnceAsync();
            Check(Wire.Calls.Count == count, "no request before the deadline");
            Time.Now += TimeSpan.FromTicks(1);
            await Watcher.PollOnceAsync();
            Check(Wire.Calls.Count == count + 1 && Wire.Calls[^1] == "LIST", "retry only the list at the deadline");
        }

        internal async Task ExpectCursor(long cursor)
        {
            Wire.Activity = after => new(OfficialFleetConnectedStatus.Accepted, 200, Version: after);
            var pause = await Watcher.PollOnceAsync();
            Check(Wire.Calls[^1] == $"ACTIVITY after={cursor} wait=25" &&
                pause == OfficialFleetConnectedWatcher.SameVersionPause, "resume waiting with the expected cursor");
        }

        public void Dispose() { Consumer.Dispose(); Watcher.Dispose(); }
    }

    internal static async Task ListRetryResumesAtHigherCursor()
    {
        foreach (var version in new[] { 100L, 102L, 103L })
        {
            using var f = new ListRetryFixture();
            await f.FailAfterActivity();
            f.Respond(version);
            await f.AdvanceToRetry(1);
            Check(f.Published.Count == 2 && f.Published[^1]?.Version == version &&
                f.Watcher.ClientSnapshot == f.Published[^1], "publish the actual list version once");
            await f.ExpectCursor(Math.Max(version, 101));
        }
    }

    internal static async Task ListRetryBacksOffWithoutWaiting()
    {
        using var f = new ListRetryFixture();
        await f.FailAfterActivity();
        f.Wire.List = () => new(OfficialFleetConnectedStatus.Accepted, 200);
        await f.AdvanceToRetry(1);
        f.Wire.List = () => throw new HttpRequestException("synthetic list failure");
        foreach (var seconds in new[] { 2, 4, 8, 16, 32, 60 })
            await f.AdvanceToRetry(seconds);
        Check(f.Published.Count == 1 && f.Watcher.ClientSnapshot is null, "failed reads cannot publish");
        f.Respond(99);
        await f.AdvanceToRetry(60);
        await f.ExpectCursor(101);
    }

    internal static async Task ListRetryDropsStaleContext()
    {
        foreach (var change in new[] { "source", "viewer", "logout", "idle", "demand", "unsupported", "refused", "dispose" })
        {
            using var f = new ListRetryFixture();
            await f.FailAfterActivity();
            switch (change)
            {
                case "source": f.Source = "officialFleet:8"; break;
                case "viewer": f.Viewer = new(OwnerB, 2); break;
                case "logout": f.Viewer = null; break;
                case "idle": f.Consumer.Dispose(); break;
                case "demand":
                    f.Consumer.Dispose();
                    f.Consumer = f.Watcher.Subscribe(_ => { });
                    break;
                case "unsupported":
                    f.Wire.List = () => new(OfficialFleetConnectedStatus.Unsupported, 404);
                    await f.AdvanceToRetry(1);
                    break;
                case "refused":
                    f.Wire.List = () => new(OfficialFleetConnectedStatus.Refused, 403);
                    await f.AdvanceToRetry(1);
                    break;
                case "dispose": f.Watcher.Dispose(); break;
            }
            f.Time.Now += TimeSpan.FromMinutes(1);
            var count = f.Wire.Calls.Count;
            f.Respond(3);
            if (change is "idle" or "logout" or "unsupported" or "dispose")
            {
                await f.Watcher.PollOnceAsync();
                Check(f.Wire.Calls.Count == count && f.Watcher.Snapshot is null, $"no stale request after {change}");
                if (change == "dispose") continue;
                if (change == "logout") f.Viewer = new(OwnerA, 1);
                else
                {
                    f.Consumer.Dispose();
                    f.Consumer = f.Watcher.Subscribe(_ => { });
                }
            }
            await f.Watcher.PollOnceAsync();
            Check(f.Wire.Calls.Count == count + 1 && f.Wire.Calls[^1] == "LIST" &&
                f.Watcher.ClientSnapshot is { Version: 3 } fresh && fresh.SourceRef == f.Source &&
                f.Viewer is { } viewer && fresh.Owner == viewer.Owner && fresh.Generation == viewer.Generation,
                $"fresh baseline after {change}");
            await f.ExpectCursor(3);
        }
    }
}
