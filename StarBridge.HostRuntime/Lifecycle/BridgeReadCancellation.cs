namespace StarBridge.HostRuntime.Lifecycle;

using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Account;

// Register explicitly audited requests before the bounded pipe queues. This never
// cancels login. Current account lookup, update preparation (download and verify
// before handoff) and the ordered device-local hangar requests are registered
// without an account context. Hangar writes honor cancellation up to the durable commit.
internal sealed class BridgeReadCancellation(CancellationToken lifetime) : IAsyncDisposable
{
    private readonly object _gate = new();
    private readonly Dictionary<(long Generation, string Id), Entry> _entries = [];
    private static readonly AsyncLocal<Entry?> HangarRequest = new();
    private enum RequestLane { None, Ordinary, Wait, OrganizationActivities, ExecHangar }

    private static RequestLane Lane(string name) => BridgeRequestPolicy.IsActivityWait(name) ? RequestLane.Wait : name switch
    {
        AccountBridgeRequestNames.GetCurrent or
        AccountBridgeRequestNames.ReadProfileDisplayCache or AccountBridgeRequestNames.GetProfileDisplayData or
        AccountBridgeRequestNames.GetProfileTimeZoneDirectory or AccountBridgeRequestNames.GetProfile or
        AccountBridgeRequestNames.GetGameIdentityPolicy or AccountBridgeRequestNames.GetCompatibilityState or
        AccountBridgeRequestNames.ReadAvatar or Updates.FlutterUpdateBridgeDispatcher.PrepareRequestName => RequestLane.Ordinary,
        ActivityBridgeRequestNames.ReadOrganizationActivities or ActivityBridgeRequestNames.ReadCommunityActivityPermissions or
        ActivityBridgeRequestNames.ResolveActivityNotification => RequestLane.OrganizationActivities,
        _ when Tools.ExecHangarBridgeDispatcher.RequiresOrderedDispatch(name) => RequestLane.ExecHangar,
        _ => RequestLane.None
    };
    private static bool IsAccountAgnostic(string name) => name is
        AccountBridgeRequestNames.GetCurrent or Updates.FlutterUpdateBridgeDispatcher.PrepareRequestName;

    internal bool Register(BridgeEnvelope request)
    {
        var lane = Lane(request.Name);
        if (lane == RequestLane.None) return true;
        try {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
        } catch (BridgeProtocolException) { return true; } // Owning dispatcher reports malformed input.
        var accountAgnostic = lane == RequestLane.ExecHangar || IsAccountAgnostic(request.Name);
        if (request.MessageType != BridgeMessageTypes.Request ||
            (request.AccountContext is null) != accountAgnostic) return true;
        lock (_gate)
        {
            var key = (request.SessionGeneration, request.CorrelationId!);
            var limit = lane switch
            {
                RequestLane.Wait => NativeHostPipeServer.ActivityWaitCapacity,
                RequestLane.ExecHangar => NativeHostPipeServer.ExecHangarQueueCapacity + 1,
                _ => BridgeProtocol.DefaultQueueCapacity + 16
            };
            if (_entries.Values.Count(e => Lane(e.Request.Name) == lane) >= limit ||
                _entries.ContainsKey(key)) return false;
            _entries.Add(key, new(request, CancellationTokenSource.CreateLinkedTokenSource(lifetime)));
            return true;
        }
    }

    internal bool Cancel(BridgeEnvelope request)
    {
        if (request.Name != "bridge.cancel") return false;
        try {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
                request.Payload.ValueKind != System.Text.Json.JsonValueKind.Object ||
                request.Payload.EnumerateObject().Count() != 1 ||
                !request.Payload.TryGetProperty("targetCorrelationId", out var target) ||
                target.ValueKind != System.Text.Json.JsonValueKind.String) return false;
            Entry? entry;
            lock (_gate) _entries.TryGetValue((request.SessionGeneration, target.GetString()!), out entry);
            return entry?.Cancel() == true;
        } catch (BridgeProtocolException) { return false; }
    }

    internal CancellationToken TokenFor(BridgeEnvelope request)
    {
        lock (_gate) return Find(request)?.Token ?? lifetime;
    }

    internal async ValueTask<BridgeDispatchBatch> DispatchExecHangarAsync(IBridgeRequestDispatcher dispatcher,
        BridgeEnvelope request, CancellationToken token)
    {
        var previous = HangarRequest.Value;
        lock (_gate) HangarRequest.Value = Find(request);
        try { return await dispatcher.DispatchAsync(request, token).ConfigureAwait(false); }
        finally { HangarRequest.Value = previous; }
    }

    internal static bool TryBeginExecHangarCommit(CancellationToken token) =>
        HangarRequest.Value is not { } entry || entry.Token != token || entry.TryBeginCommit();

    private Entry? Find(BridgeEnvelope request) => request.CorrelationId is { } id &&
        _entries.TryGetValue((request.SessionGeneration, id), out var entry) && ReferenceEquals(entry.Request, request)
            ? entry : null;

    internal async ValueTask CompleteAsync(BridgeEnvelope request)
    {
        Entry? entry;
        lock (_gate)
        {
            entry = Find(request);
        }
        if (entry is null) return;
        await entry.DisposeAsync().ConfigureAwait(false);
        lock (_gate) if (ReferenceEquals(Find(request), entry))
            _entries.Remove((request.SessionGeneration, request.CorrelationId!));
    }

    public async ValueTask DisposeAsync()
    {
        Entry[] entries;
        lock (_gate) { entries = _entries.Values.ToArray(); _entries.Clear(); }
        foreach (var entry in entries) await entry.DisposeAsync().ConfigureAwait(false);
    }

    private sealed class Entry(BridgeEnvelope request, CancellationTokenSource source) : IAsyncDisposable
    {
        private readonly object _gate = new();
        private Task? _cancellation;
        private bool _commitStarted;
        private bool _disposed;
        internal BridgeEnvelope Request { get; } = request;
        internal CancellationToken Token { get; } = source.Token;
        internal bool Cancel()
        {
            lock (_gate) try {
                if (_disposed || _commitStarted) return false;
                // CancelAsync marks the token synchronously but runs callbacks
                // away from the pipe reader. The actual work retains its slot.
                _cancellation ??= Observe(source.CancelAsync());
                return true;
            } catch (ObjectDisposedException) { return false; }
        }
        internal bool TryBeginCommit()
        {
            lock (_gate)
            {
                if (_disposed || Token.IsCancellationRequested) return false;
                // Every replacement by this request shares the first claim.
                _commitStarted = true;
                return true;
            }
        }
        private static async Task Observe(Task cancellation)
        {
            try { await cancellation.ConfigureAwait(false); }
            catch (Exception) { /* Callback failure cannot undo cancellation or close the connection. */ }
        }
        public async ValueTask DisposeAsync()
        {
            Task? cancellation;
            lock (_gate) { _disposed = true; cancellation = _cancellation; }
            if (cancellation is not null) await cancellation.ConfigureAwait(false);
            source.Dispose();
        }
    }
}
