using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Realtime
{
    internal sealed partial class RelayRealtimeClient
    {
        internal Func<Action?>? ActivitiesConnected { get; set; }
        internal bool IsConnectedForActivities { get { lock (_gate) return _state == State.Connected; } }

        private void PrepareActivitiesConnected(CancellationToken token)
        {
            if (ActivitiesConnected is not { } prepare) return;
            token.ThrowIfCancellationRequested();
            try { if (prepare() is { } publish) _ = Task.Run(publish); }
            catch { /* Optional observers cannot break the stream. */ }
        }
    }
}

namespace StarBridge.HostRuntime.Account
{
    internal sealed partial class ScmAccountBridgeHost
    {
        private sealed partial class ActivitiesModule
        {
            private int _activityHintPending;

            internal void ObserveActivityEvent(string type, JsonElement data)
            {
                // Realtime v1 still classifies and advances this event as an
                // ordinary legacy hint. Only a scoped v1 activity hint may
                // ask an already attached activity page to refresh.
                if (type != "activities.changed" || data.ValueKind != JsonValueKind.Object ||
                    !data.TryGetProperty("schemaVersion", out var version) || !version.TryGetInt32(out var schema) || schema != 1 ||
                    !data.TryGetProperty("scopeType", out var kind) || kind.ValueKind != JsonValueKind.String ||
                    !data.TryGetProperty("scopeId", out var id) || id.ValueKind != JsonValueKind.String)
                    return;
                var scope = Volatile.Read(ref _activitiesScope);
                if (scope is null || !kind.ValueEquals(scope.Type) || !id.ValueEquals(scope.Id)) return;
                RecordActivityHint();
                if (Interlocked.Exchange(ref _activityHintPending, 1) != 0) return;
                var connection = ActivityConnectionGeneration;
                _ = Task.Run(() =>
                {
                    lock (_activitiesScopeGate)
                    {
                        Interlocked.Exchange(ref _activityHintPending, 0);
                        if (!HasScope(scope) || !IsCurrentActivityRead(scope.Owner, scope.Generation, connection) ||
                            ActivityBlock(scope.Organization) is not null) return;
                        var delivery = NewActivityDelivery(scope.Owner, scope.Generation, connection);
                        host.PublishActivityInvalidated(scope.Generation, connection, scope.Reference,
                            delivery.WithCurrent(() => ActivityBlock(scope.Organization) is null));
                    }
                });
            }
        }
    }
}
