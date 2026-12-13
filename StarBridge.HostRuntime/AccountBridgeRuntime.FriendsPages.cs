using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private readonly FriendsDirectoryPageStore _friendPages = new();
    private long _friendPageRevision;
    private void InvalidateFriendsPages(long _) => RetireFriendsPages();
    private void RetireFriendsPages()
    {
        Interlocked.Increment(ref _friendPageRevision);
        _friendPages.Clear();
    }
    private BridgeEnvelope PrepareFriendsPageResponse(BridgeEnvelope request, BridgeEnvelope response,
        FriendsDisplayTransaction? transaction)
    {
        if (request.Name == AccountBridgeRequestNames.ExecuteFriend)
            return PrepareFriendsCommandPages(request, response, transaction);
        if (request.Name != AccountBridgeRequestNames.ReadFriends || response.Status != BridgeResponseStatuses.Ok)
            return response;
        // D590: an unpaged search reply carries search and matched-friend avatars, so bound it to
        // a frame. Unpaged directory reads (older clients only) keep their earlier behaviour.
        if (!FriendsReader.WantsPagedResponse(request.Payload))
            return FriendsReader.ParseQuery(request.Payload) is null ? response
                : TrimFriendsAvatarsToFrame(request, response, BridgeProtocol.MaximumFrameBytes * 3 / 4);
        if (transaction?.Current != true || response.AccountContext is not { } owner)
            return BridgeEnvelope.CancelledResponse(request);
        var current = transaction.CaptureSnapshotCurrent();
        try
        {
            var payload = _friendPages.Open(response.Payload, owner, request.SessionGeneration, "fresh", current);
            return current() ? response with { Payload = payload } : BridgeEnvelope.CancelledResponse(request);
        }
        catch (AccountBridgeHostException error)
        { return BridgeEnvelope.ErrorResponse(request, new(error.Code, "Directory snapshot is unavailable. Refresh and try again.", error.Retryable)); }
    }

    internal static BridgeEnvelope TrimFriendsAvatarsToFrame(BridgeEnvelope request, BridgeEnvelope response, int limit)
    {
        var size = JsonSerializer.SerializeToUtf8Bytes(response, BridgeProtocol.JsonOptions).Length;
        if (size <= limit)
            return response;

        if (response.Payload.ValueKind == JsonValueKind.Object)
        {
            var payload = JsonNode.Parse(response.Payload.GetRawText())!.AsObject();
            var searchRows = payload["results"] as JsonArray;
            var otherRows = payload.Where(group => group.Key != "results")
                .Select(group => group.Value).OfType<JsonArray>().SelectMany(rows => rows);
            var rowsByTrimOrder = LargestAvatarsFirst(searchRows ?? []).Concat(LargestAvatarsFirst(otherRows));
            // Estimate savings per row to avoid reserializing the entire payload for each removal.
            foreach (var row in rowsByTrimOrder)
            {
                var before = JsonSerializer.SerializeToUtf8Bytes(row, BridgeProtocol.JsonOptions).Length;
                row.Remove("avatarImageData");
                var after = JsonSerializer.SerializeToUtf8Bytes(row, BridgeProtocol.JsonOptions).Length;
                size -= before - after;
                if (size <= limit)
                    break;
            }

            // Verify the complete trimmed frame once against the limit.
            var trimmed = response with { Payload = JsonSerializer.SerializeToElement(payload, BridgeProtocol.JsonOptions) };
            if (JsonSerializer.SerializeToUtf8Bytes(trimmed, BridgeProtocol.JsonOptions).Length <= limit)
                return trimmed;
        }

        return BridgeEnvelope.ErrorResponse(request,
            new("friends.snapshot_too_large", "Friends list is too large to display. Refresh and try again.", true));

        // Avatar data is an ASCII data URI. Sort by its length and keep rows in place.
        static IEnumerable<JsonObject> LargestAvatarsFirst(IEnumerable<JsonNode?> rows) => rows.OfType<JsonObject>()
            .Select(row => (Row: row, Avatar: row["avatarImageData"] as JsonValue))
            .Where(entry => entry.Avatar is not null && entry.Avatar.TryGetValue<string>(out _))
            .OrderByDescending(entry => entry.Avatar!.GetValue<string>().Length)
            .Select(entry => entry.Row);
    }

    private BridgeDispatchBatch ReadFriendsPage(BridgeEnvelope request, CancellationToken token)
    {
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            BridgeEnvelopeValidator.RequireAccountContext(request.Name, request.AccountContext);
            token.ThrowIfCancellationRequested();
            var fields = request.Payload.EnumerateObject().Select(p => p.Name).ToArray();
            if (request.MessageType != "request" || fields.Distinct().Count() != fields.Length ||
                fields.Any(name => name is not ("schemaVersion" or "snapshotId" or "offset" or "displayRequestId")) ||
                request.Payload.GetProperty("schemaVersion").GetInt32() != 1 ||
                request.Payload.GetProperty("snapshotId").GetString() is not { } id || !Guid.TryParseExact(id, "N", out _))
                throw new AccountBridgeHostException("friends.invalid_request");
            if (request.SessionGeneration != Generation) throw new BridgeStaleGenerationException(request.SessionGeneration, Generation);
            if (_host is not ScmAccountBridgeHost scm) throw new AccountBridgeHostException("friends.read_unavailable");
            scm.RequireFriendsPageContext(request.AccountContext!);
            var partition = "fresh";
            if (request.Payload.TryGetProperty("displayRequestId", out var origin))
            {
                if (origin.GetString() is not { Length: > 0 and <= 1024 } displayRequestId)
                    throw new AccountBridgeHostException("friends.invalid_request");
                partition = "display:" + displayRequestId;
            }
            // This projection never refreshes credentials or mutates identity.
            // Keeping it outside the account IO lane also lets pending directory
            // reads consume their own cached pages without taking another slot.
            var payload = _friendPages.Read(id, request.Payload.GetProperty("offset").GetInt32(), request.AccountContext!, request.SessionGeneration, partition);
            // A concurrent credential failure may leave generation unchanged.
            // Recheck the actual session after materializing the bounded page.
            scm.RequireFriendsPageContext(request.AccountContext!);
            token.ThrowIfCancellationRequested();
            return new(BridgeEnvelope.Response(request, payload), []);
        }
        catch (AccountBridgeHostException error)
        { return new(BridgeEnvelope.ErrorResponse(request, new(error.Code, "Directory snapshot is unavailable. Refresh and try again.", error.Retryable)), []); }
        catch (BridgeProtocolException error)
        { return new(BridgeEnvelope.ErrorResponse(request, new(error.Code, "Directory snapshot scope has changed.")), []); }
        catch (Exception error) when (error is InvalidOperationException or KeyNotFoundException or FormatException or ArgumentException)
        { return new(BridgeEnvelope.ErrorResponse(request, new("friends.invalid_request", "Invalid directory page request.")), []); }
    }
}
