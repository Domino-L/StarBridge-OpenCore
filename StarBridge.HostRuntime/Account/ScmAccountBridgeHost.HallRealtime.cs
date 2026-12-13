using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private CancellationTokenSource? _hallLifetime;
    private Task _hallExited = Task.CompletedTask;
    private sealed record HallSubscriptions(long Generation, long Trade, long Market, long Self, long Inbox);
    private HallSubscriptions _hallSubscriptions = new(-1, 0, 0, 0, 0);
    private long _hallConfirmationSerial;
    private long _hallUnavailableGeneration = -1;
    internal event Action<long, object>? HallRealtimeChanged;

    private HallSubscriptions CurrentHallSubscriptions
    {
        get
        {
            var state = Volatile.Read(ref _hallSubscriptions);
            return state.Generation == Generation ? state : new(-1, 0, 0, 0, 0);
        }
    }

    internal long HallTradeConnection => CurrentHallSubscriptions.Trade;
    internal long HallInboxConnection => CurrentHallSubscriptions.Inbox;
    private object HallRevision()
    {
        var state = CurrentHallSubscriptions;
        return new { revision = Interlocked.Read(ref _marketplaceRevision), hallConnection = state.Trade,
            marketConnection = state.Market, selfConnection = state.Self,
            hallPushUnavailable = Volatile.Read(ref _hallUnavailableGeneration) == Generation };
    }

    private void PublishHallHealth(HallSubscriptions next)
    {
        var before = CurrentHallSubscriptions;
        Volatile.Write(ref _hallSubscriptions, next);
        if (before.Trade != next.Trade)
            HallRealtimeChanged?.Invoke(Generation, new { kind = "tradeHealth", connection = next.Trade });
        if (before.Market != next.Market || before.Self != next.Self)
            HallRealtimeChanged?.Invoke(Generation, new { kind = "orderHealth",
                marketConnection = next.Market, selfConnection = next.Self });
        if (before.Inbox != next.Inbox) InvalidateHallInbox();
    }

    private void ConfirmHallSubscription(string subscription)
    {
        var state = CurrentHallSubscriptions with { Generation = Generation };
        switch (subscription)
        {
            case "trade" when state.Trade == 0: state = state with { Trade = ++_hallConfirmationSerial }; break;
            case "market" when state.Market == 0: state = state with { Market = ++_hallConfirmationSerial }; break;
            case "self" when state.Self == 0: state = state with { Self = ++_hallConfirmationSerial }; break;
            case "inbox" when state.Inbox == 0: state = state with { Inbox = ++_hallConfirmationSerial }; break;
            default: return;
        }
        PublishHallHealth(state);
    }

    private void InvalidateHallInbox()
    {
        Interlocked.Increment(ref _inboxScmRevision);
        HallRealtimeChanged?.Invoke(Generation, new { kind = "inboxHealth", connection = HallInboxConnection });
    }

    private void StopHallRealtime()
    {
        var lifetime = _hallLifetime;
        _hallLifetime = null;
        if (lifetime is not null)
        {
            lifetime.Cancel();
            _ = _hallExited.ContinueWith(_ => lifetime.Dispose(), CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        }
        PublishHallHealth(new(Generation, 0, 0, 0, 0));
        _accountRealtimeStopCompletion = Task.WhenAll(_accountRealtimeStopCompletion, _hallExited);
    }

    private void StartHallRealtime(ScmOAuthSession session, BridgeAccountContext owner, long generation)
    {
        var inbox = OAuthPkceClient.CanReadHallInbox(session);
        var trades = OAuthPkceClient.CanReadHallTrades(session);
        if (_hallLifetime is not null || !inbox && !trades || !_oauth.HallRealtimeConfigured) return;
        var lifetime = new CancellationTokenSource();
        _hallLifetime = lifetime;
        Volatile.Write(ref _hallUnavailableGeneration, -1);
        var previous = _hallExited;
        var token = lifetime.Token;
        bool Current() => MarketTraderOwnerCurrent(owner, generation) && ReferenceEquals(_hallLifetime, lifetime);
        async Task<string> Issue(CancellationToken cancellation)
        {
            await _mutationGate.WaitAsync(cancellation).ConfigureAwait(false);
            try
            {
                if (!Current()) throw new OperationCanceledException(cancellation);
                var current = RequireSession(owner);
                var (ticket, active) = await _oauth.IssueHallTicketAsync(current, inbox, trades, cancellation).ConfigureAwait(false);
                lock (_realtimeGate)
                {
                    if (!Current()) throw new OperationCanceledException(cancellation);
                    RequireSameSession(current, active);
                    _session = active;
                }
                return ticket;
            }
            finally { _mutationGate.Release(); }
        }
        var scope = FriendScope(owner, generation);
        string? TraderReference(long member, string rowKey)
        {
            long viewer;
            lock (_marketTraderGate)
            {
                viewer = _marketTraderViewer is { } lookup && lookup.Scope == scope &&
                         lookup.Completion.Task.IsCompletedSuccessfully ? lookup.Completion.Task.Result : 0;
            }
            return viewer <= 0 ? null : RegisterMarketTrader(member, rowKey, viewer, scope, owner, generation);
        }
        string? OrderTraderReference(JsonElement row)
        {
            // Same extraction as the REST listing path (PrepareMarketTraderReferencesAsync).
            var number = ScmMarketplaceReader.At(row, "orderNumber");
            return TraderReference(ScmMarketplaceReader.At(row, "creatorId").TryGetInt64Safe() ?? 0,
                number.ValueKind == JsonValueKind.String ? number.GetString()! : "");
        }
        void ObserveHallInboxMessage()
        {
            if (HallInboxConnection == 0) ConfirmHallSubscription("inbox");
            else InvalidateHallInbox();
        }
        void Dispatch(string kind, JsonElement row)
        {
            lock (_realtimeGate)
            {
                if (!Current()) return;
                switch (kind)
                {
                    case "authorization-required":
                        Volatile.Write(ref _hallUnavailableGeneration, generation);
                        return;
                    case "connected":
                        // A slow retry after a refusal got through: pushes are available again.
                        Volatile.Write(ref _hallUnavailableGeneration, -1);
                        return;
                    case "disconnected":
                        PublishHallHealth(new(generation, 0, 0, 0, 0));
                        return;
                    case "transaction-subscribe-confirm":
                        ConfirmHallSubscription("trade");
                        return;
                    case "new-message":
                        if (Marketplace.MarketplaceChat.Id(row, "id") <= 0 ||
                            ScmHallProjection.Number(row, "type") is null) return;
                        ObserveHallInboxMessage();
                        _ = DeliverStationPushAsync(_session ?? session, owner, generation, row.Clone(), Current);
                        return;
                    case "unread-count-update":
                        if (ScmHallProjection.Number(row, "total") is >= 0)
                            ObserveHallInboxMessage();
                        return;
                }
                if (ScmHallProjection.OrderConfirmation(kind, row) is { } subscription)
                {
                    ConfirmHallSubscription(subscription);
                    return;
                }
                var projected = kind == "transaction-event"
                    ? ScmHallProjection.Trade(row, reviewer => _oauth.HallReviewerBlocked(session, reviewer),
                        member => TraderReference(member, ""))
                    : ScmHallProjection.Order(row, OrderTraderReference);
                if (projected is not null) HallRealtimeChanged?.Invoke(generation, projected);
            }
        }
        var connection = new ScmHallRealtimeConnection(_oauth.HallRealtimeEndpoint, inbox, trades, Issue,
            _oauth.HallRealtimeTransport, Dispatch);
        _hallExited = Task.Run(async () =>
        {
            await previous.ConfigureAwait(false);
            if (trades)
            {
                try { await PrepareOptionalMarketTraderReferencesAsync(owner, generation, token).ConfigureAwait(false); }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { return; }
            }
            await connection.RunAsync(token).ConfigureAwait(false);
        });
    }
}
