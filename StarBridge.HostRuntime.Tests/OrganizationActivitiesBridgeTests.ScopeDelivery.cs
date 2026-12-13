using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task RejectScopeReuseAcrossAccountsAndGenerationsAsync()
    {
        foreach (var subject in new[] { "fixture-owner", "fixture-replacement" })
        {
            using var fixture = new Fixture();
            var oldRef = await fixture.AttachAsync();
            var generation = fixture.Host.Generation;
            var owner = fixture.Host.CurrentContext;
            fixture.ChangeAccount(subject);
            Check(fixture.Host.Generation != generation && (owner == fixture.Host.CurrentContext) == (subject == "fixture-owner"),
                "fixture exercises both renewed generation and a different account");
            Check(await fixture.AttachAsync() != oldRef, "the new owner attaches with an independent scope reference");
            var calls = 0;
            fixture.Wire.Reply = _ => { calls++; return Response(Activities(true)); };
            foreach (var name in new[] { Read, ReadPermissions, SavePermissions, Scope })
            {
                var body = name == SavePermissions
                    ? (object)new { schemaVersion = 1, scopeRef = oldRef, activityPermissions = Edit("old", "old") }
                    : new { schemaVersion = 1, scopeRef = oldRef };
                Error(await fixture.DispatchAsync(name, body), "activities.staleScope");
            }
            Check(calls == 0, "old references are rejected before relay I/O");
        }
    }

    private static async Task RejectActivityResponseAfterDispatchBeforePipeSendAsync()
    {
        foreach (var name in new[] { Read, ReadPermissions, SavePermissions })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            using var host = new HostBridgeDispatcher("fixture-host");
            using var preferences = new HostBridgeDispatcher("fixture-preferences");
            using var composite = new CompositeBridgeDispatcher(host, new NativeAccountRuntimeBinding(fixture.Runtime), preferences);
            using var pause = new PauseActivityReply(composite, name);
            using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            var token = lifetime.Token;
            var pair = InMemoryBridgeConnection.CreatePair();
            await using var client = pair.Left;
            await using var connection = pair.Right;
            var server = NativeHostPipeServer.ServeConnectionAsync(connection, pause, token);
            await using var replies = client.ReadAllAsync(token).GetAsyncEnumerator(token);
            ValueTask Send(string request, string id, object body) => client.SendAsync(
                BridgeEnvelope.Request(request, id, fixture.Host.Generation, body, fixture.Host.CurrentContext), token);
            async Task<BridgeEnvelope> Receive(string id)
            {
                while (await replies.MoveNextAsync())
                {
                    if (replies.Current.MessageType == BridgeMessageTypes.Event) continue;
                    Check(replies.Current.CorrelationId == id, $"expected {id} next, got {replies.Current.CorrelationId}");
                    return replies.Current;
                }
                throw new InvalidOperationException("Fixture pipe closed before the response.");
            }
            try
            {
                fixture.Wire.Reply = _ => name == Read ? Response(Activities(true)) : Response(Projection("revision", "fingerprint"));
                await Send(name, "old-a", name == SavePermissions
                    ? (object)new { schemaVersion = 1, scopeRef, activityPermissions = Edit("revision", "fingerprint") }
                    : new { schemaVersion = 1, scopeRef });
                var checkedReply = await pause.Dispatched.Task.WaitAsync(token);
                Ok(checkedReply.Response);
                Check(StarBridge.HostRuntime.ActivityResponseDelivery.For(checkedReply.Response)?.IsCurrent() == true, "the real dispatch completed with a current scope");
                if (name == Read)
                {
                    await Send(Scope, "open-b", new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = "other-community" });
                    Check(Ok(await Receive("open-b")).GetProperty("scopeRef").GetString() != scopeRef, "new scope responds first");
                }
                else if (name == ReadPermissions)
                {
                    await Send(Scope, "close-a", new { schemaVersion = 1, scopeRef });
                    Check(Ok(await Receive("close-a")).GetProperty("closed").GetBoolean(), "close responds first");
                }
                else fixture.ChangeAccount();
                pause.Release.TrySetResult();
                Error(await Receive("old-a"), "activities.staleScope");
            }
            finally
            {
                pause.Release.TrySetResult();
                lifetime.Cancel();
                try { await server; }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { }
            }
        }
    }

    private sealed class PauseActivityReply(IBridgeRequestDispatcher inner, string pausedName) : IBridgeRequestDispatcher
    {
        internal TaskCompletionSource<BridgeDispatchBatch> Dispatched { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TaskCompletionSource Release { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public event Action<BridgeEnvelope>? EventReady { add => inner.EventReady += value; remove => inner.EventReady -= value; }

        public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
        {
            var result = await inner.DispatchAsync(request, token);
            if (request.Name == pausedName)
            {
                Dispatched.TrySetResult(result);
                await Release.Task.WaitAsync(token);
            }
            return result;
        }

        public void Dispose() => Release.TrySetResult();
    }
}
