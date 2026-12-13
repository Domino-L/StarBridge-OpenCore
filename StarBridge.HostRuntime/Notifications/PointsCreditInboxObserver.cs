using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Notifications;

internal sealed class PointsCreditInboxObserver(PointsCreditNotices notices,
    Func<(BridgeAccountContext? Context, long Generation)> current)
{
    internal BridgeEnvelope Append(BridgeEnvelope request, BridgeEnvelope response, CancellationToken token)
    {
        if (request.Name != AccountBridgeRequestNames.ReadNotificationInbox ||
            request.AccountContext is null || response.AccountContext is not { } replyOwner ||
            response.Status != BridgeResponseStatuses.Ok || response.SessionGeneration != request.SessionGeneration)
            return response;

        var owner = current();
        if (owner.Context is not { } context || owner.Generation != request.SessionGeneration ||
            !Matches(context, request.AccountContext) || !Matches(context, replyOwner)) return response;
        bool Current() => !token.IsCancellationRequested && current() == owner;
        if (!Current()) return response;

        try
        {
            var rows = notices.Read(context);
            if (rows.Length == 0 || !Current() || response.Payload.ValueKind != JsonValueKind.Object ||
                !response.Payload.TryGetProperty("schemaVersion", out var version) ||
                version.ValueKind != JsonValueKind.Number || !version.TryGetInt32(out var schema) || schema != 1 ||
                !response.Payload.TryGetProperty("items", out var existing) || existing.ValueKind != JsonValueKind.Array)
                return response;

            var payload = JsonNode.Parse(response.Payload.GetRawText())!.AsObject();
            var items = payload["items"]!.AsArray();
            foreach (var row in rows.Take(Math.Max(0, 5000 - items.Count)))
            {
                var identity = "localPoints" + row.EntryId.ToString(CultureInfo.InvariantCulture);
                var reference = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(identity)))[..32].ToLowerInvariant();
                var culture = CultureInfo.InvariantCulture;
                items.Add(JsonSerializer.SerializeToNode(new
                {
                    reference,
                    category = "system",
                    source = "local",
                    priority = "normal",
                    title = "点数到账 +" + row.Delta.ToString("N0", culture),
                    body = "余额 " + row.BalanceAfter.ToString("N0", culture),
                    createdAt = row.CreatedAt,
                    read = true,
                    actionTarget = "points_shop",
                    actionLabel = "",
                    isAvailable = true,
                    pointsEntryId = row.EntryId,
                    pointsKind = row.Kind,
                    pointsSourceKey = row.SourceKey,
                    pointsDelta = row.Delta,
                    pointsBalanceAfter = row.BalanceAfter
                }));
            }
            return Current() ? response with { Payload = JsonSerializer.SerializeToElement(payload) } : response;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
        { return response; }
    }

    private static bool Matches(BridgeAccountContext left, BridgeAccountContext right) =>
        string.Equals(left.Environment, right.Environment, StringComparison.OrdinalIgnoreCase) &&
        string.Equals(left.Authority, right.Authority, StringComparison.OrdinalIgnoreCase) &&
        string.Equals(left.Subject, right.Subject, StringComparison.Ordinal);
}
