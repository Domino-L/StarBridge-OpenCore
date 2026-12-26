using System.Collections.Frozen;
using System.Diagnostics;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    public PointsOwnershipState PointsOwnership { get; }

    private readonly object _pointsReadinessGate = new();
    private (BridgeAccountContext Context, long Generation)? _pointsReadyOwner;
    // The host reads ownership only after something asks for it (the overlay), never on its own:
    // startup, cached display and local account actions stay free of HTTP.
    private bool _pointsOwnershipWanted;
    private (BridgeAccountContext Context, long Generation)? _pointsReadPending;
    private Task _pointsOwnershipRefresh = Task.CompletedTask;
    internal Task PointsOwnershipRefresh => Volatile.Read(ref _pointsOwnershipRefresh);

    internal const string PointsReadSummary = "points.readSummary";
    internal const string PointsReadCatalog = "points.readCatalog";
    internal const string PointsReadOwned = "points.readOwned";
    internal const string PointsReadEntries = "points.readEntries";
    internal const string PointsRedeem = "points.redeem";
    internal const string PointsSyncScm = "points.syncScm";
    internal const string PointsChangedEvent = "points.changed";

    internal static IReadOnlyList<string> PointsRequests => PointsRequestNames.All;

    private static class PointsRequestNames
    {
        internal static readonly IReadOnlyList<string> All = Array.AsReadOnly(new[]
        {
            PointsReadSummary, PointsReadCatalog, PointsReadOwned, PointsReadEntries, PointsRedeem, PointsSyncScm
        });
    }

    private IReadOnlyList<string> PointsCapabilities =>
        !_disposed && PointsReadLifetime is { IsClosed: false } && _host is ScmAccountBridgeHost scm
            ? scm.PointsCapabilities
            : [];

    private AsyncWorkRetirement? PointsReadLifetime =>
        _firstUseCandidate ? Volatile.Read(ref _firstUseInstallation)?.ActiveRequestLifetime : _requestRetirement;

    private bool IsPointsReadOwner(BridgeAccountContext context, long generation) =>
        !_disposed && PointsReadLifetime is { IsClosed: false } &&
        _host is ScmAccountBridgeHost scm && scm.IsPointsReadOwner(context, generation);

    private void ObservePointsReadiness(long generation)
    {
        lock (_pointsReadinessGate)
        {
            if (generation != Generation) return;
            var context = _host.CurrentContext;
            PointsOwnership.InvalidateOwner(context, generation);
            (BridgeAccountContext Context, long Generation)? readyOwner = context is not null && IsPointsReadOwner(context, generation)
                ? (context, generation)
                : null;
            // Record the readiness edge even if its read fails. Losing access rearms it.
            if (_pointsReadyOwner == readyOwner) return;
            _pointsReadyOwner = readyOwner;
            _pointsReadPending = null;
            if (readyOwner is not { } owner) return;
            if (_pointsOwnershipWanted) QueuePointsOwnershipRefresh(owner.Context, owner.Generation, proactive: true);
            else _pointsReadPending = owner;
        }
    }

    private void DemandPointsOwnership()
    {
        lock (_pointsReadinessGate)
        {
            if (_disposed) return;
            _pointsOwnershipWanted = true;
            if (_pointsReadPending is not { } owner) return;
            _pointsReadPending = null;
            QueuePointsOwnershipRefresh(owner.Context, owner.Generation, proactive: true);
        }
    }

    private (BridgeAccountContext? Owner, long Read) CapturePointsOwnershipRequest(BridgeEnvelope request)
    {
        var read = request.Name == PointsReadOwned ? PointsOwnership.BeginRead() : 0;
        // Use the canonical context, since request environments and authorities may differ in casing.
        var owner = read != 0 || request.Name == PointsRedeem ? _host.CurrentContext : null;
        return (owner, read);
    }

    private void CompletePointsOwnershipRequest(BridgeEnvelope request,
        (BridgeAccountContext? Owner, long Read) ownership, BridgeEnvelope response)
    {
        if (ownership.Owner is not { } owner || response.Status != BridgeResponseStatuses.Ok) return;
        if (ownership.Read != 0)
            ApplyPointsOwnedReply(owner, request.SessionGeneration, ownership.Read, response.Payload);
        else if (response.Payload.TryGetProperty("balance", out _))
            QueuePointsOwnershipRefresh(owner, request.SessionGeneration);
    }

    private void QueuePointsOwnershipRefresh(BridgeAccountContext context, long generation, bool proactive = false)
    {
        if (!IsPointsReadOwner(context, generation) || _host is not ScmAccountBridgeHost scm) return;
        // Background reads participate in host retirement independently of the triggering request.
        var lease = PointsReadLifetime?.Enter(CancellationToken.None);
        if (lease is null) return;
        var read = PointsOwnership.BeginRead();
        var refresh = Task.Run(async () =>
        {
            using (lease)
            {
                try
                {
                    var owned = proactive
                        ? await scm.ReadPointsOwnershipOnceAsync(context, generation, lease.Token).ConfigureAwait(false)
                        : await scm.SendPointsAsync(context, generation, new(PointsReadOwned), lease.Token).ConfigureAwait(false);
                    if (lease.IsCurrent) ApplyPointsOwnedReply(context, generation, read, owned);
                }
                catch (OperationCanceledException) when (!lease.IsCurrent) { }
                catch (Exception failure)
                {
                    try { Trace.TraceWarning("Points ownership refresh failed ({0}).", failure.GetType().Name); }
                    catch (Exception) { /* A trace listener must not fault background work. */ }
                }
            }
        });
        Volatile.Write(ref _pointsOwnershipRefresh, refresh);
    }

    private void ApplyPointsOwnedReply(BridgeAccountContext context, long generation, long read, JsonElement reply)
    {
        // The points bridge validated the owned rows. Legacy entitlements are a separate projection.
        var items = reply.TryGetProperty("items", out var rows)
            ? rows.EnumerateArray().Select(row => row.GetProperty("itemId").GetString()!)
                .ToFrozenSet(StringComparer.Ordinal)
            : null; // The only successful owned reply without rows is notLive.
        PointsOwnership.ApplyRead(context, generation, read, items);
        PointsOwnershipLog.Write(ledger: true, items is null ? null : rows.GetArrayLength(),
            items?.Contains(PointsOwnershipLog.Nightshade) == true, IsPointsReadOwner(context, generation));
    }
}

internal static class PointsOwnershipLog
{
    internal const string Nightshade = "visor.nightshade-v2";

    internal static void Write(bool ledger, int? count, bool nightshade, bool bound)
    {
        try
        {
            var source = ledger ? "ledger cache=miss" : "overlay cache=hit";
            var result = count switch
            {
                null when ledger => "notLive",
                null => bound ? "notRead" : "unbound",
                0 => "empty",
                _ => $"{count} items"
            };
            Trace.TraceInformation("Points ownership read: source={0} result={1} nightshade={2} bound={3}",
                source, result, nightshade ? "yes" : "no", bound ? "yes" : "no");
        }
        catch (Exception) { /* A failing trace listener must not interrupt ownership reads. */ }
    }
}
