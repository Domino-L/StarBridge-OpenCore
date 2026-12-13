using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task FinishStartedActivityResponseDuringTransportAsync()
    {
        foreach (var reconnect in new[] { false, true })
        foreach (var name in new[] { SubmitBallot, Read, SavePermissions, "notificationInbox.resolveActivity" })
        {
            using var fixture = new Fixture(profileRead: false);
            fixture.Wire.Send = async (request, token) =>
            {
                if (request.RequestUri!.AbsolutePath == "/api/notifications") return Response(FixtureActivityInbox());
                if (request.RequestUri.AbsolutePath == CommunityPermissionsPath)
                    return request.Method == HttpMethod.Post
                        ? Response(new { code = "ACTIVITY_PERMISSIONS_CONFLICT" }, HttpStatusCode.Conflict)
                        : Response(Projection("new revision", "read-back"));
                if (request.Method == HttpMethod.Get) return Response(PollActivityRead(false));
                using var write = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                return Response(PollReceipt(write.RootElement.GetProperty("operationId").GetString()!, "ballot"));
            };

            await fixture.AttachAsync();
            var blocked = new TaskCompletionSource<BridgeEnvelope>(TaskCreationOptions.RunContinuationsAsynchronously);
            var resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            await using var pipe = await ActivityPipe.StartAsync(fixture, async (frame, token) =>
            {
                if (frame.MessageType != BridgeMessageTypes.Response || frame.Name != name) return;
                blocked.TrySetResult(frame);
                await resume.Task.WaitAsync(token);
            });

            var scopeRef = Ok(await pipe.RoundTripAsync(Scope,
                new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode })).GetProperty("scopeRef").GetString();
            var item = Ok(await pipe.RoundTripAsync("notificationInbox.read", new { schemaVersion = 1 })).GetProperty("items")[0];
            object body = name switch
            {
                SubmitBallot => new { schemaVersion = 1, scopeRef, command = PollIntents()[1].Command },
                SavePermissions => new { schemaVersion = 1, scopeRef, activityPermissions = Edit("old revision", "prior fingerprint") },
                "notificationInbox.resolveActivity" => new { schemaVersion = 1, reference = item.GetProperty("reference").GetString() },
                _ => new { schemaVersion = 1, scopeRef }
            };
            var id = await pipe.SendAsync(name, body);
            var selected = await blocked.Task.WaitAsync(pipe.Token);
            if (name == SavePermissions)
                Check(selected.Error?.Code == "ACTIVITY_PERMISSIONS_CONFLICT" &&
                    selected.Payload.GetProperty("activityPermissions").GetProperty("revision").ValueEquals("new revision"),
                    "the old error contains actual personal-editor read-back");
            else Ok(selected);
            Task retirement = Task.CompletedTask;
            try
            {
                if (reconnect) fixture.Host.ObserveActivitiesRealtimeConnection(fixture.Host.CurrentContext!, fixture.Host.Generation);
                else
                {
                    retirement = Task.Run(() => fixture.ChangeAccount());
                    while (fixture.Host.HasAttachedActivities) await Task.Delay(1, pipe.Token);
                }
            }
            finally { resume.TrySetResult(); }
            var completed = await pipe.ReceiveAsync(id);
            Check(SameEnvelope(completed, selected),
                "the writer finishes exactly the frame it started");
            await retirement.WaitAsync(pipe.Token);
            await pipe.AssertReadyAsync();
        }
    }

    private static async Task PollDisconnectDoesNotReplayAsync()
    {
        using var fixture = new Fixture();
        var dispatched = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        var transportExited = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var calls = 0;
        fixture.Wire.Send = async (request, token) =>
        {
            if (request.Method == HttpMethod.Get) return Response(PollActivityRead(false));
            ++calls;
            using var document = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            dispatched.TrySetResult(document.RootElement.GetProperty("operationId").GetString()!);
            try { await Task.Delay(Timeout.InfiniteTimeSpan, token); }
            finally { transportExited.TrySetResult(); }
            throw new InvalidOperationException("The fixture write must be cancelled on disconnect.");
        };

        await using var pipe = await ActivityPipe.StartAsync(fixture);
        var scopeRef = await fixture.AttachAsync();
        await pipe.SendAsync(SubmitBallot, new { schemaVersion = 1, scopeRef, command = PollIntents()[1].Command });
        Check(Guid.TryParseExact(await dispatched.Task.WaitAsync(pipe.Token), "N", out _), "Host assigns an ID before sending");
        await pipe.DisconnectAsync();
        await transportExited.Task.WaitAsync(pipe.Token);
        await using (var replacement = await pipe.ReconnectAsync())
        {
            await replacement.AssertReadyAsync();
            var replacementScopeRef = Ok(await replacement.RoundTripAsync(Scope,
                new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode })).GetProperty("scopeRef").GetString();
            Ok(await replacement.RoundTripAsync(Read, new { schemaVersion = 1, scopeRef = replacementScopeRef }));
            Check(calls == 1, "a new pipe can read back without replaying the disconnected write");
        }
    }

    private static bool SameEnvelope(BridgeEnvelope first, BridgeEnvelope second) =>
        JsonNode.DeepEquals(JsonSerializer.SerializeToNode(first, Json), JsonSerializer.SerializeToNode(second, Json));

    private sealed class ActivityPipe : IAsyncDisposable
    {
        private readonly Fixture _fixture;
        private readonly CompositeBridgeDispatcher _composite;
        private readonly CancellationTokenSource _lifetime;
        private readonly IBridgeConnection _client;
        private readonly IAsyncEnumerator<BridgeEnvelope> _frames;
        private readonly Task _server;
        private readonly bool _ownsComposite;
        private bool _disconnected;

        private ActivityPipe(Fixture fixture, CompositeBridgeDispatcher composite, CancellationTokenSource lifetime,
            IBridgeConnection client, Task server, bool ownsComposite)
        {
            _fixture = fixture;
            _composite = composite;
            _lifetime = lifetime;
            _client = client;
            _server = server;
            _ownsComposite = ownsComposite;
            _frames = client.ReadAllAsync(Token).GetAsyncEnumerator(Token);
        }

        internal CancellationToken Token => _lifetime.Token;

        internal static Task<ActivityPipe> StartAsync(Fixture fixture,
            Func<BridgeEnvelope, CancellationToken, Task>? beforeSend = null,
            Func<IBridgeRequestDispatcher, IBridgeRequestDispatcher>? wrapDispatcher = null) =>
            ConnectAsync(fixture, new CompositeBridgeDispatcher(new HostBridgeDispatcher(HostInstance, () => fixture.Host.Generation),
                new NativeAccountRuntimeBinding(fixture.Runtime), new HostBridgeDispatcher("fixture-preferences")),
                ownsComposite: true, beforeSend, wrapDispatcher);

        internal async Task<ActivityPipe> ReconnectAsync()
        {
            await DisconnectAsync();
            await WaitForServerAsync();
            return await ConnectAsync(_fixture, _composite, ownsComposite: false);
        }

        private static async Task<ActivityPipe> ConnectAsync(Fixture fixture, CompositeBridgeDispatcher composite,
            bool ownsComposite, Func<BridgeEnvelope, CancellationToken, Task>? beforeSend = null,
            Func<IBridgeRequestDispatcher, IBridgeRequestDispatcher>? wrapDispatcher = null)
        {
            var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            var name = "cx-activities-" + Guid.NewGuid().ToString("N");
            var listener = new NamedPipeBridgeListener(name);
            var accepting = listener.AcceptAsync(lifetime.Token);
            try
            {
                var client = await new NamedPipeBridgeConnector(name).ConnectAsync(TimeSpan.FromSeconds(5), lifetime.Token);
                var connection = await accepting;
                return new(fixture, composite, lifetime, client, ServeAsync(connection), ownsComposite);
            }
            catch
            {
                lifetime.Cancel();
                lifetime.Dispose();
                if (ownsComposite) composite.Dispose();
                throw;
            }

            async Task ServeAsync(IBridgeConnection connection)
            {
                await using (connection)
                {
                    var transport = beforeSend is null ? connection : new PausedTransport(connection, beforeSend);
                    await NativeHostPipeServer.ServeConnectionAsync(transport, wrapDispatcher?.Invoke(composite) ?? composite, lifetime.Token);
                }
            }
        }

        internal async Task<string> SendAsync(string name, object body)
        {
            var id = Guid.NewGuid().ToString("N");
            await _client.SendAsync(BridgeEnvelope.Request(name, id, _fixture.Host.Generation, body, _fixture.Host.CurrentContext), Token);
            return id;
        }

        internal async Task<BridgeEnvelope> RoundTripAsync(string name, object body)
        {
            var id = await SendAsync(name, body);
            return await ReceiveAsync(id);
        }

        internal async Task AssertReadyAsync()
        {
            var generation = _fixture.Host.Generation;
            CheckHostReady(await RoundTripAsync(HostReady, new { schemaVersion = 1 }), generation);
        }

        internal async Task<BridgeEnvelope> ReceiveAsync(string id)
        {
            while (await ReceiveAnyAsync())
                if (_frames.Current.CorrelationId == id) return _frames.Current;
            throw new InvalidOperationException("The fixture pipe closed before its requested response.");
        }

        internal async ValueTask<bool> ReceiveAnyAsync()
        {
            while (await _frames.MoveNextAsync())
            {
                Check(_frames.Current.Error?.Code != BridgeErrorCodes.InvalidEnvelope, "the pipe returned bridge.invalid_envelope");
                if (_frames.Current.MessageType != BridgeMessageTypes.Event) return true;
            }
            return false;
        }

        internal async ValueTask DisconnectAsync()
        {
            if (_disconnected) return;
            _disconnected = true;
            await _client.DisposeAsync();
        }

        private async Task WaitForServerAsync()
        {
            try { await _server; }
            // The production accept loop treats I/O failure on an explicitly disconnected peer as local to that pipe.
            catch (IOException) when (_disconnected) { }
        }

        public async ValueTask DisposeAsync()
        {
            try
            {
                await _frames.DisposeAsync();
                await _lifetime.CancelAsync();
                try { await WaitForServerAsync(); }
                catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { }
            }
            finally
            {
                if (!_disconnected) await _client.DisposeAsync();
                _lifetime.Dispose();
                if (_ownsComposite) _composite.Dispose();
            }
        }

        private sealed class PausedTransport(IBridgeConnection connection,
            Func<BridgeEnvelope, CancellationToken, Task> beforeSend) : IBridgeConnection
        {
            public async ValueTask SendAsync(BridgeEnvelope envelope, CancellationToken token = default)
            {
                await beforeSend(envelope, token);
                await connection.SendAsync(envelope, token);
            }

            public IAsyncEnumerable<BridgeEnvelope> ReadAllAsync(CancellationToken token = default) => connection.ReadAllAsync(token);
            public ValueTask DisposeAsync() => ValueTask.CompletedTask;
        }
    }
}
