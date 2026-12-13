using System.Net;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Friends;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

internal sealed partial class SharingDefaultsInitializer(
    SharingDefaultsStore store,
    IFriendSharingRemote friends,
    IEventSharingRemote events,
    Func<(BridgeAccountContext? Context, long Generation)> current,
    Func<BridgeAccountContext, long, bool>? canPublish = null)
{
    private readonly SemaphoreSlim _gate = new(1, 1);
    private (BridgeAccountContext? Context, long Generation) _attempted;

    internal async Task InitializeAsync(CancellationToken token)
    {
        var scope = current();
        if (scope.Context is not { } owner) return;
        var generation = scope.Generation;
        await _gate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            if (!CanPublish() || scope == _attempted) return;
            _attempted = scope;
            // Serialize against another Host using the same local data root.
            using var receiptLock = store.Lock(owner);
            await InitializeLaneAsync(store, owner, true, async () =>
            {
                var saved = await friends.ReadFriendSharingAsync(owner, generation, token).ConfigureAwait(false);
                return (saved.Revision, saved.OperationId);
            }, async operation =>
            {
                EnsureCurrent();
                await friends.SaveFriendSharingAsync(owner, generation, 0, operation,
                    FriendSharedFields.All, token).ConfigureAwait(false);
            }, IsCurrent, CanPublish).ConfigureAwait(false);
            await InitializeLaneAsync(store, owner, false, async () =>
            {
                var saved = await events.ReadEventsAsync(owner, generation, token).ConfigureAwait(false);
                return (saved.Revision, saved.OperationId);
            }, async operation =>
            {
                EnsureCurrent();
                // Membership discovery is independent of initial account defaults.
                // The join flow writes explicit choices for an exact membership.
                var on = new SharedEventChoice(true, SharedActivityEventTypes.All);
                var settings = new SharedEventPreferences(on, []).ValidatedCopy();
                await events.SaveEventsAsync(owner, generation, 0, operation, true, settings, token,
                    canDefault: null, basisRevision: 0).ConfigureAwait(false);
            }, IsCurrent, CanPublish).ConfigureAwait(false);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        finally { _gate.Release(); }

        bool IsCurrent() => !token.IsCancellationRequested && current() == scope;
        bool CanPublish() => IsCurrent() && canPublish?.Invoke(owner, generation) != false;
        void EnsureCurrent() { if (!IsCurrent()) throw new OperationCanceledException(); }
    }

    private static async Task InitializeLaneAsync(SharingDefaultsStore store, BridgeAccountContext owner, bool friend,
        Func<Task<(long Revision, string? Operation)>> read, Func<string, Task> save, Func<bool> current, Func<bool> canPublish)
    {
        try
        {
            if (!canPublish()) return;
            var receipt = store.Read(owner);
            var lane = friend ? receipt.Friend : receipt.Events;
            if (lane?.Complete == true) return;

            var (revision, operation) = await read().ConfigureAwait(false);
            if (!current()) return;
            if (revision > 0)
            {
                var applied = lane is not null && lane.Operation.ToString("N") == operation;
                Commit(new(lane?.Operation ?? Guid.Empty, Complete: true, Applied: applied));
                return;
            }

            // Keep the operation across restarts so a later read can recognize
            // our own revision if the write succeeded but its response was lost.
            if (!canPublish()) return;
            var created = lane is null;
            if (lane is null)
            {
                lane = new(Guid.NewGuid());
                Commit(lane);
            }
            try
            {
                await save(lane.Operation.ToString("N")).ConfigureAwait(false);
                Commit(lane with { Complete = true, Applied = true });
            }
            catch (AccountBridgeHostException error) when (SharingConsentErrors.IsBlock(error.Code))
            {
                // Consent blocks before HTTP. Only a previously uncertain write
                // still needs its operation ID for a later authoritative read.
                if (created) store.Write(owner, receipt, current);
            }
            catch (Exception error) when (error is AccountBridgeHostException { Code: "events.conflict" or "events.server_upgrade_required" } or
                HttpRequestException { StatusCode: HttpStatusCode.Conflict })
            {
                // Only a saved record ends the lane (R1 P1-1): a 409 such as
                // events.membership_changed leaves revision 0, so retry next login.
                var (after, _) = await read().ConfigureAwait(false);
                if (current() && after > 0) Commit(lane with { Complete = true });
            }

            void Commit(SharingDefaultsStore.Lane value) =>
                store.Write(owner, friend ? receipt with { Friend = value } : receipt with { Events = value }, current);
        }
        catch (Exception error) when (error is AccountBridgeHostException or HttpRequestException or
            OperationCanceledException or IOException or UnauthorizedAccessException or JsonException or ArgumentException)
        {
            // The next login reads the authoritative revision again. The
            // existing settings controls still handle explicit saves.
        }
    }

    internal async Task<BridgeDispatchBatch> DispatchNoticeAsync(BridgeEnvelope request, CancellationToken token)
    {
        var scope = current();
        var showing = request.Name == "privacy.markSharingDefaultsNoticeSeen";
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var body = request.Payload;
            var fields = body.EnumerateObject().ToArray();
            if (request.MessageType != BridgeMessageTypes.Request ||
                fields.Select(field => field.Name).Distinct(StringComparer.Ordinal).Count() != fields.Length ||
                fields.Any(field => field.Name != "schemaVersion" &&
                    (!showing || field.Name is not ("baseSeen" or "hangarSeen") ||
                        field.Value.ValueKind is not (JsonValueKind.True or JsonValueKind.False))) ||
                body.GetProperty("schemaVersion").GetInt32() != 1) throw new JsonException();
            if (scope.Context is not { } owner || request.AccountContext != owner ||
                request.SessionGeneration != scope.Generation || !Current())
                throw new OperationCanceledException();
            if (!showing) await InitializeAsync(token).ConfigureAwait(false);
            await _gate.WaitAsync(token).ConfigureAwait(false);
            try
            {
                if (!Current()) throw new OperationCanceledException();
                using var receiptLock = showing ? store.Lock(owner) : null;
                var receipt = store.Read(owner);
                var markBase = showing && (!body.TryGetProperty("baseSeen", out var baseSeen) || baseSeen.GetBoolean()) &&
                    (receipt.NoticeFriend || receipt.NoticeEvents);
                var markHangar = showing && body.TryGetProperty("hangarSeen", out var hangarSeen) && hangarSeen.GetBoolean() &&
                    receipt.NoticeHangar;
                if (markBase || markHangar)
                {
                    receipt = receipt with { Seen = receipt.Seen || markBase, HangarSeen = receipt.HangarSeen || markHangar };
                    store.Write(owner, receipt, Current);
                }
                return new(BridgeEnvelope.Response(request, new
                {
                    schemaVersion = 1, friend = receipt.NoticeFriend, events = receipt.NoticeEvents, hangar = receipt.NoticeHangar,
                    hangarScope = receipt.NoticeHangar ? receipt.HangarNoticeScope : null
                }), []);
            }
            finally { _gate.Release(); }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or
            InvalidOperationException or KeyNotFoundException or ArgumentException or FormatException)
        {
            return new(BridgeEnvelope.ErrorResponse(request,
                new("privacy.sharing_defaults_unavailable", "Sharing defaults status is unavailable.", true)), []);
        }
        bool Current() => !token.IsCancellationRequested && current() == scope;
    }
}
