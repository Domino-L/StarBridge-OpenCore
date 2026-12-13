using System.Text.Json;
using System.Globalization;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.HostRuntime.PartyRooms;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    internal LocalRecordsRuntime? LocalRecords { get; set; }
    internal object LocalRecordsCommitGate { get; } = new();

    private void StopLocalRecordsForLocalMode()
    {
        lock (LocalRecordsCommitGate)
        {
            LocalRecords?.Stop();
            _localModeSessionLoopsStopped = true;
        }
    }

    private bool OwnsLocalRecords(BridgeAccountContext owner, long generation) =>
        !_disposed && !_localModeSessionLoopsStopped && Generation == generation && GameplayTimeContext == owner;

    private void RecordListing(BridgeAccountContext owner, long generation, string? operation, JsonElement payload, object result)
    {
        if (!OwnsLocalRecords(owner, generation) || LocalRecords is not { } records ||
            operation is not ("create" or "delete")) return;
        LocalRecordsRuntime.Ignore(() =>
        {
            var value = JsonSerializer.SerializeToElement(result);
            var number = RecordText(payload, "id") ?? RecordText(payload, "orderNumber") ?? RecordText(payload, "scmListingId");
            if (value.TryGetProperty("result", out var resultValue))
                number ??= RecordText(resultValue, "orderNumber") ?? RecordText(resultValue, "scmListingId") ??
                    (resultValue.ValueKind is JsonValueKind.String or JsonValueKind.Number ? resultValue.ToString() : null);
            records.Count(owner, operation == "create" ? "tradesListed" : "tradesCancelled", receipt: number, current: () => OwnsLocalRecords(owner, generation));
        });
    }

    private void RecordTrade(BridgeAccountContext owner, long generation, string? operation, JsonElement payload, object result)
    {
        if (!OwnsLocalRecords(owner, generation) || LocalRecords is not { } records) return;
        LocalRecordsRuntime.Ignore(() =>
        {
            var value = JsonSerializer.SerializeToElement(result);
            void Completed(JsonElement row)
            {
                if (RecordText(row, "transactionNumber") is not { } id) return;
                var role = RecordText(row, "actorRole");
                if (role is "buyer" or "seller")
                {
                    var status = MarketplaceTradePolicy.Number(row, "transactionStatus");
                    var complete = status == 2 && MarketplaceTradePolicy.Number(row, "deliveryStatus") == 3;
                    var completedAt = DateTimeOffset.TryParse(MarketplaceTradePolicy.Text(row, "completionTime"),
                        CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out var at) ? at : (DateTimeOffset?)null;
                    records.ObserveTrade(owner, id, role, complete, status == 1, completedAt, () => OwnsLocalRecords(owner, generation));
                }
            }
            if (operation == "list" && value.TryGetProperty("rows", out var rows))
                foreach (var row in rows.EnumerateArray()) Completed(row);
            else if (operation == "detail") Completed(value);
            else
            {
                var number = RecordText(payload, "transactionNumber");
                if (payload.TryGetProperty("data", out var data)) number ??= RecordText(data, "transactionNumber");
                if (number is null) return;
                if (operation == "receive") records.Count(owner, "tradesBuy", receipt: number, current: () => OwnsLocalRecords(owner, generation));
                if (operation == "cancel") records.Count(owner, "tradesCancelled", receipt: number, current: () => OwnsLocalRecords(owner, generation));
            }
        });
    }

    private void RecordRally(BridgeAccountContext owner, long generation, JsonElement body)
    {
        if (!OwnsLocalRecords(owner, generation)) return;
        var action = RecordText(body, "action");
        var organization = RecordText(body, "sourceRef");
        if (action is "start" or "respond")
            LocalRecords?.Count(owner, action == "start" ? "ralliesStarted" : "ralliesJoined",
                organization, RecordText(body, action == "start" ? "operationId" : "rallyId"),
                () => OwnsLocalRecords(owner, generation));
    }

    private void RecordRoomCommand(BridgeAccountContext owner, long generation, JsonElement payload, RoomCommandView result)
    {
        if (!OwnsLocalRecords(owner, generation) || LocalRecords is not { } records) return;
        var action = RecordText(payload, "operation");
        var directory = result.AuthorizedOverlayDirectory ?? result.Directory;
        bool Current() => OwnsLocalRecords(owner, generation);
        if (result.Status == "pending" && action is "join" or "inviteJoin")
        {
            if (payload.TryGetProperty("data", out var data) && RecordText(data, "roomId") is { } pending)
            {
                records.Room(owner, generation, pending, null, "pending", current: Current);
                if (directory?.CurrentRoomId == pending) RecordRoomMembership(owner, generation, pending);
            }
        }
        else if (result.Status == "joined" && action is "create" or "join" or "inviteJoin")
        {
            var room = directory?.CurrentRoomId;
            if (room is null && payload.TryGetProperty("data", out var data)) room = RecordText(data, "roomId");
            records.Room(owner, generation, room, null, action == "create" ? "roomsCreated" : "roomsJoined", current: Current);
        }
        else if (result.Status is "left" or "closed" && action is "leave" or "close")
            records.Room(owner, generation, null, null, end: true, current: Current);
    }

    private void RecordRoomMembership(BridgeAccountContext owner, long generation, string? room, bool heartbeat = false) =>
        LocalRecords?.Room(owner, generation, room, null, heartbeat: heartbeat,
            current: () => OwnsLocalRecords(owner, generation));

    private static string? RecordText(JsonElement value, string name) =>
        value.ValueKind == JsonValueKind.Object && value.TryGetProperty(name, out var text) &&
        text.ValueKind == JsonValueKind.String && text.GetString() is { } id && LocalRecordsRuntime.ValidId(id) ? id : null;
}
