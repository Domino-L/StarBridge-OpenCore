using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    // A renewable read lease keeps UI demand separate from notification preferences.
    // The existing activity scheduler renews it; a disconnected client releases it.
    private readonly object _connectedClientGate = new();
    private IDisposable? _connectedClientSubscription;
    private Timer? _connectedClientExpiry;
    private ConnectedClientPage? _connectedClientPage;
    private long _connectedClientRenewed;
    private sealed record ConnectedClientPage(OfficialFleetConnectedTarget Viewer, string Source,
        OfficialFleetConnectedSnapshot Snapshot, JsonElement Projection, string Reference, DateTimeOffset Until, Action<int> Current);
    private OfficialFleetConnectedSnapshot? ConnectedClientSnapshot => _connectedWatcher?.ClientSnapshot;

    private void ReleaseConnectedClient()
    {
        lock (_connectedClientGate)
        {
            _connectedClientExpiry?.Dispose();
            _connectedClientExpiry = null;
            _connectedClientSubscription?.Dispose();
            _connectedClientSubscription = null;
            _connectedClientPage = null;
        }
    }

    private async ValueTask<BridgeDispatchBatch> DispatchConnectedClientAsync(BridgeEnvelope request, CancellationToken token)
    {
        string source = "";
        BridgeDispatchBatch Reply(object value) => new(BridgeEnvelope.Response(request, value), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var owner = _host.CurrentContext;
            var generation = Generation;
            if (request.MessageType != BridgeMessageTypes.Request || ConnectedViewer() is not { } viewer ||
                viewer.Owner != owner || viewer.Generation != generation || request.AccountContext != owner ||
                request.SessionGeneration != generation || _host is not ScmAccountBridgeHost scm)
                return new(BridgeEnvelope.ErrorResponse(request, new("official_fleet.identity_unavailable", "Fleet unavailable.")), []);
            Profiles.LocalPersonalProfileStore.RejectDuplicates(request.Payload);
            if (request.Payload.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "sourceRef" or "readRef" or "offset")) ||
                request.Payload.GetProperty("schemaVersion").GetInt32() != 1 ||
                request.Payload.GetProperty("sourceRef").GetString() is not { } requested ||
                !OfficialFleetConnectedContract.IsSourceRef(requested)) throw OfficialFleetReadModel.Invalid();
            source = requested;
            if (_connectedWatcher is null || scm.ObservedOfficialFleetSource(owner!, generation) != source)
                return Reply(OfficialFleetConnectedProjection.Unavailable(source));
            lock (_connectedClientGate)
            {
                _connectedClientSubscription ??= SubscribeOfficialFleetConnected(_ => { });
                _connectedClientRenewed = System.Diagnostics.Stopwatch.GetTimestamp();
                _connectedClientExpiry ??= new Timer(_ =>
                {
                    lock (_connectedClientGate)
                        if (System.Diagnostics.Stopwatch.GetElapsedTime(_connectedClientRenewed) >= TimeSpan.FromSeconds(45)) ReleaseConnectedClient();
                });
                _connectedClientExpiry.Change(TimeSpan.FromSeconds(45), Timeout.InfiniteTimeSpan);
            }
            if (request.Name == "officialFleet.waitConnectedActivity")
            {
                var before = ConnectedClientSnapshot;
                var changed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                using var subscription = SubscribeOfficialFleetConnected(next => { if (next != before) changed.TrySetResult(); });
                if (ConnectedClientSnapshot != before) changed.TrySetResult();
                try { await changed.Task.WaitAsync(TimeSpan.FromSeconds(20), token).ConfigureAwait(false); }
                catch (TimeoutException) { }
                if (ConnectedViewer() != viewer || scm.ObservedOfficialFleetSource(owner!, generation) != source)
                    return new(BridgeEnvelope.ErrorResponse(request, new("official_fleet.identity_unavailable", "Fleet unavailable.")), []);
                return Reply(new { schemaVersion = 2, sourceRef = source, changed = changed.Task.IsCompletedSuccessfully });
            }
            if (request.Payload.TryGetProperty("readRef", out var readRef))
            {
                ConnectedClientPage? page;
                lock (_connectedClientGate) page = _connectedClientPage;
                var offset = request.Payload.GetProperty("offset").GetInt32();
                if (page is null || page.Viewer != viewer || page.Source != source || page.Reference != readRef.GetString() ||
                    page.Snapshot != ConnectedClientSnapshot || scm.IdentityClockForConnectedActivity.GetUtcNow() >= page.Until)
                    return Reply(OfficialFleetConnectedProjection.Unavailable(source));
                return Reply(ConnectedClientSlice(page, offset));
            }
            var captured = ConnectedClientSnapshot;
            var until = scm.IdentityClockForConnectedActivity.GetUtcNow();
            Action<int>? currentPage = null;
            var projection = await scm.ProjectConnectedMembersAsync(owner!, generation, source,
                () => ConnectedClientSnapshot, token, value => until = value, value => currentPage = value).ConfigureAwait(false);
            if (ConnectedViewer() != viewer) return Reply(OfficialFleetConnectedProjection.Unavailable(source));
            if (projection.GetProperty("availability").GetString() != "available" || captured is null || captured != ConnectedClientSnapshot)
                return Reply(OfficialFleetConnectedProjection.Unavailable(source));
            var first = new ConnectedClientPage(viewer, source, captured, projection, Guid.NewGuid().ToString("N"), until, currentPage!);
            lock (_connectedClientGate) _connectedClientPage = first;
            return Reply(ConnectedClientSlice(first, 0));
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is AccountBridgeHostException or InvalidOperationException or
            JsonException or KeyNotFoundException or IOException or HttpRequestException or FormatException or OverflowException)
        { return Reply(OfficialFleetConnectedProjection.Unavailable(source)); }
    }

    private static JsonElement ConnectedClientSlice(ConnectedClientPage page, int offset)
    {
        page.Current(offset);
        var node = System.Text.Json.Nodes.JsonNode.Parse(page.Projection.GetRawText())!.AsObject();
        var rows = node["members"]!.AsArray();
        var total = rows.Count;
        if (offset < 0 || offset > total || offset % 100 != 0) throw OfficialFleetReadModel.Invalid();
        node["members"] = new System.Text.Json.Nodes.JsonArray(rows.Skip(offset).Take(100).Select(row => row!.DeepClone()).ToArray());
        node["totalCount"] = total;
        node["offset"] = offset;
        node["nextOffset"] = offset + 100 < total ? offset + 100 : null;
        node["readRef"] = page.Reference;
        var result = JsonSerializer.SerializeToElement(node);
        page.Current(offset);
        return result;
    }
}
