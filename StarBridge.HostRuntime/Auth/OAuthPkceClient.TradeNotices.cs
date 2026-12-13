using System.Globalization;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.HostRuntime.Notifications;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    // The memory-only inbox projection itself never calls ObserveStationReceipt.
    // RegisterStationPage keeps receipt registration on the existing Windows poll fallback path.
    // SCM timestamps are Unix milliseconds or ISO/local date strings; offsetless dates use UTC.
    internal sealed record NotificationMessagePage(
        StarBridge.Core.TrustSafety.NotificationItemContract[] Items, bool HasMore, int Skipped,
        string Boundary, long? Total);

    internal async Task<StarBridge.Core.TrustSafety.NotificationItemContract[]> ReadNotificationMessagesAsync(
        ScmOAuthSession session, Func<bool> current, CancellationToken token, object? lifetimeGate = null) =>
        (await ReadNotificationMessagePageAsync(session, 1, current, token, lifetimeGate)).Items;

    internal async Task<NotificationMessagePage> ReadNotificationMessagePageAsync(
        ScmOAuthSession session, int page, Func<bool> current, CancellationToken token, object? lifetimeGate = null, bool observeFirstPage = true)
    {
        lifetimeGate ??= _notificationTradeGate;
        if (!session.Capabilities.Contains("profile.read", StringComparer.Ordinal)) return new([], false, 0, "", null);
        var scope = CaptureStationRead(ChatOwner(session), current, lifetimeGate);
        var data = await HallSendAsync(session, "marketplace-notices", "page", HttpMethod.Get,
            $"member/message/page?pageNo={page.ToString(CultureInfo.InvariantCulture)}&pageSize=50", null, current, token);
        if (data.ValueKind != JsonValueKind.Object || !data.TryGetProperty("list", out var list) ||
            list.ValueKind != JsonValueKind.Array) throw new ScmApiProtocolException("Invalid message page.");
        if (page == 1 && observeFirstPage) RegisterStationPage(scope, list, current, lifetimeGate, inboxPoll: true);
        var items = new List<StarBridge.Core.TrustSafety.NotificationItemContract>();
        var seen = new HashSet<long>();
        foreach (var row in list.EnumerateArray().Take(50))
        {
            if (row.ValueKind != JsonValueKind.Object ||
                !row.TryGetProperty("id", out var idValue) || idValue.ValueKind != JsonValueKind.Number ||
                !idValue.TryGetInt64(out var id) || id <= 0 || !seen.Add(id)) continue;
            var type = MarketplaceTradePolicy.Number(row, "type");
            if (type is not (0 or 1 or 2)) continue;
            if (!row.TryGetProperty("createTime", out var time)) continue;
            DateTimeOffset created;
            if (time.ValueKind == JsonValueKind.Number && time.TryGetInt64(out var milliseconds))
            {
                try { created = DateTimeOffset.FromUnixTimeMilliseconds(milliseconds); }
                catch (ArgumentOutOfRangeException) { continue; }
            }
            else if (time.ValueKind != JsonValueKind.String ||
                !DateTimeOffset.TryParse(time.GetString() is { Length: > 40 } longTime ? longTime[..40] : time.GetString(),
                    System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.AssumeUniversal, out created)) continue;
            string Text(string key, int max)
            {
                var value = row.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
                var safe = SafeNotificationText(row, value.Length > max ? value[..max] : value);
                return safe.Length > 0 || key != "title" ? safe : "系统通知";
            }
            var isRead = row.TryGetProperty("isRead", out var read) &&
                (read.ValueKind == JsonValueKind.True || read.ValueKind == JsonValueKind.Number &&
                    read.TryGetInt32(out var readFlag) && readFlag == 1);
            var subType = MarketplaceTradePolicy.Number(row, "subType") ?? -1;
            var rawTitle = TradeNotificationEvent.TextField(row, "title");
            // Shown only on an exact match; classification also sees through zero-width
            // characters and any Unicode spaces (final check P2).
            var tradeTitle = TradeNotificationEvent.InboxStationTitle(rawTitle);
            var classTitle = InboxClassText(rawTitle);
            var knownTitle = TradeNotificationEvent.InboxStationTitle(classTitle);
            var order = NotificationOrder(row);
            var trade = type == 1 || type == 0 && (knownTitle.Length > 0 || order.ValueKind == JsonValueKind.Object ||
                HasInboxTransactionId(row) || subType is >= 1 and <= 10 || HasInboxTradeKeyword(classTitle) ||
                HasInboxTradeKeyword(InboxClassText(TradeNotificationEvent.TextField(row, "content"))));
            var chat = type == 2;
            var local = new TradeNotificationEvent("", chat, null,
                type == 0 ? InboxSystemTradeSubtype(subType, knownTitle) : subType, tradeTitle, "", "", "",
                knownTitle == "收货提醒");
            var title = trade || chat
                ? type == 0 && tradeTitle.Length == 0 ? "交易提醒" : local.InboxTitle()
                : Text("title", 2000);
            var body = trade || chat ? InboxStructuredTradeBody(local, row, order) : Text("content", 20000);
            string? reference = null;
            if (trade && TradeNotificationEvent.StationTransactionNumber(row, order, "") is { Length: > 0 } number)
            {
                lock (lifetimeGate)
                lock (_notificationTradeGate)
                {
                    if (!current() || scope.Epoch != _stationReceiptEpoch)
                        throw new AccountBridgeHostException("marketplace.context_changed");
                    var candidate = NotificationTradeReference(scope.Owner, number);
                    if (candidate.Length > 0) reference = candidate;
                }
            }
            items.Add(new("scm:" + id.ToString(System.Globalization.CultureInfo.InvariantCulture),
                trade ? "trade" : chat ? "tradeChat" : "system",
                type == 1 && subType is 1 or 4 or 6 ? "action_required" : "normal",
                title, body, created.ToUniversalTime(),
                isRead ? created : null, "",
                trade ? "marketplace_trade" : chat ? "marketplace_chat" : "",
                reference, "scm", "", true));
        }
        var received = list.GetArrayLength();
        long? reportedTotal = data.TryGetProperty("total", out var total) &&
            total.ValueKind == JsonValueKind.Number && total.TryGetInt64(out var count) && count >= 0
            ? count : null;
        var hasMore = reportedTotal is { } n ? n > page * 50L : received >= 50;
        // Compare upstream order, including rows that the inbox privacy projection drops.
        var boundary = string.Join(",", list.EnumerateArray().Take(50).Select(row =>
            row.ValueKind == JsonValueKind.Object && row.TryGetProperty("id", out var value) &&
            value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out var id)
                ? id.ToString(CultureInfo.InvariantCulture)
                : "-"));
        return new(items.ToArray(), hasMore, received - items.Count, boundary, reportedTotal);
    }

    // Inbox copy uses the order snapshot. The Windows card has its own projection.
    private static string InboxStructuredTradeBody(TradeNotificationEvent notice, JsonElement row, JsonElement order)
    {
        const int bodyLimit = 200;
        if (order.ValueKind != JsonValueKind.Object) return notice.InboxBody();

        var identifiers = new[] { Identifier(row, "transactionId"), Identifier(order, "transactionId"),
                Identifier(order, "orderNumber"), Identifier(row, "userId"), Identifier(row, "senderId"),
                Identifier(order, "traderId") }
            .Select(InboxWithoutControls).Where(id => id.Length > 0)
            .Distinct(StringComparer.OrdinalIgnoreCase).OrderByDescending(id => id.Length).ToArray();
        var identifierDigits = identifiers.Select(id => new string(id.Where(char.IsAsciiDigit).ToArray()))
            .Where(digits => digits.Length > 0).Select(InboxCanonicalDigits).ToHashSet(StringComparer.Ordinal);

        string Name(JsonElement source, string key) => InboxClip(
            ReplaceNotificationIdentifiers(InboxWithoutControls(TradeNotificationEvent.TextField(source, key)), identifiers),
            maxElements: 60, maxLength: 120);

        static string Identifier(JsonElement source, string key) =>
            source.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.Number &&
            value.TryGetInt64(out _) ? value.GetRawText() : TradeNotificationEvent.TextField(source, key);

        // SCM's Long serializer writes large values as strings; accept both forms.
        long? Figure(string key) =>
            order.TryGetProperty(key, out var value) &&
            (value.ValueKind == JsonValueKind.Number ? value.TryGetInt64(out var number)
                : value.ValueKind == JsonValueKind.String && long.TryParse(value.GetString(),
                    NumberStyles.None, CultureInfo.InvariantCulture, out number)) &&
            !identifierDigits.Contains(number.ToString(CultureInfo.InvariantCulture))
                ? number : null;

        string Items(string key)
        {
            if (!order.TryGetProperty(key, out var items) || items.ValueKind != JsonValueKind.Array) return "";
            var names = string.Join("、", items.EnumerateArray().Select(item => Name(item, "name"))
                .Where(name => name.Length > 0).Take(3));
            if (names.Length == 0) return "";
            var count = items.GetArrayLength();
            var countText = count.ToString(CultureInfo.InvariantCulture);
            var suffix = count > 3 && !identifierDigits.Contains(countText) ? $"（共 {countText} 件）" : "";
            return InboxClip(names, maxLength: 60 - suffix.Length) + suffix;
        }

        var peer = Name(order, "traderName");
        if (notice.Chat) return peer.Length > 0 ? Finish($"{peer} 发来了交易私信") : notice.InboxBody();

        var product = Name(order, "productName");
        var given = Items("providedItems");
        var wanted = notice.SubType == 8 && !notice.ReceiptReminder ? Items("wantedItems") : "";
        var item = given.Length > 0 ? given : product;
        if (peer.Length == 0 && item.Length == 0 && wanted.Length == 0) return notice.InboxBody();

        var quantity = Figure("quantity") is >= 1 and <= 999999 and { } q
            ? $" ×{q.ToString(CultureInfo.InvariantCulture)}" : "";
        var amount = Figure("amount") is >= 0 and { } a
            ? $"，金额 {a.ToString("N0", CultureInfo.InvariantCulture)} UEC" : "";
        var goods = (item.Length > 0 ? item : "物品") + quantity;
        var swapItem = InboxClip(item, maxLength: 60);
        var evaluationItem = item.Length > 0 ? $" · {item}" : "";

        if (notice.ReceiptReminder) return Finish($"请确认收货：{goods}");
        return notice.SubType switch
        {
            // SCM emits these exact titles for the two directions of subtype 1.
            1 when notice.Title == "新的购买申请" => Application($"申请购买 {goods}", amount),
            1 when notice.Title == "新的出售申请" => Application($"申请向你出售 {goods}", amount),
            1 => WithPeer($"发起了交易申请：{goods}", $"新的交易申请：{goods}"),
            2 => WithPeer($"已同意交易：{goods}", $"交易申请已被同意：{goods}"),
            3 or 10 => Finish($"交易已取消：{goods}"),
            4 => WithPeer($"已发货：{goods}", $"交易已发货：{goods}", "，请确认收货"),
            5 or 9 => Finish($"交易已完成：{goods}"),
            6 => WithPeer("给你留了评价" + evaluationItem, "有新的交易评价" + evaluationItem),
            7 => Finish($"交易已超时取消：{goods}"),
            // SCM sends this to the listing owner; providedItems are the owner's, wantedItems what the applicant gives.
            8 when item.Length > 0 && wanted.Length > 0 => Application($"申请用 {wanted} 交换你的 {swapItem}"),
            8 when item.Length > 0 => Application($"申请交换你的 {swapItem}"),
            8 when wanted.Length > 0 => Application($"申请用 {wanted} 交换"),
            8 => Application("申请交换"),
            _ => notice.InboxBody(),
        };

        static string Finish(string text, string tail = "") =>
            InboxClip(text, maxLength: bodyLimit - 1 - tail.Length) + tail + "。";

        string WithPeer(string text, string withoutPeer, string tail = "") => peer.Length == 0
            ? Finish(withoutPeer, tail)
            : Finish(InboxClip(peer, maxLength: bodyLimit - 2 - text.Length - tail.Length) + " " + text, tail);

        string Application(string text, string tail = "") => WithPeer(text, "有人" + text, tail);
    }

    private static string InboxCanonicalDigits(string digits) =>
        digits.TrimStart('0') is { Length: > 0 } canonical ? canonical : "0";

    private static string InboxWithoutControls(string value)
    {
        var result = new StringBuilder(value.Length);
        foreach (var rune in value.EnumerateRunes())
            if (Rune.GetUnicodeCategory(rune) is not (UnicodeCategory.Control or UnicodeCategory.Format or
                UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator))
                result.Append(rune);
        return result.ToString().Trim();
    }

    private static string InboxClip(string text, int maxElements = int.MaxValue, int maxLength = int.MaxValue)
    {
        var index = 0;
        var previous = 0;
        var elements = 0;
        while (index < text.Length && elements < maxElements)
        {
            var next = index + StringInfo.GetNextTextElementLength(text.AsSpan(index));
            if (next > maxLength) break;
            previous = index;
            index = next;
            elements++;
        }
        if (index == text.Length) return text;
        if (index == maxLength || elements == maxElements) index = previous;
        return text[..index].TrimEnd() + "…";
    }

    // For classification only: drop format characters (zero-width, BOM) and every Unicode space.
    private static string InboxClassText(string text) =>
        new(text.Where(c => !char.IsWhiteSpace(c) &&
            System.Globalization.CharUnicodeInfo.GetUnicodeCategory(c) != System.Globalization.UnicodeCategory.Format).ToArray());

    private static bool HasInboxTradeKeyword(string text) =>
        text.Contains("交易", StringComparison.Ordinal) || text.Contains("订单", StringComparison.Ordinal) ||
        text.Contains("收货", StringComparison.Ordinal) || text.Contains("发货", StringComparison.Ordinal);

    private static bool HasInboxTransactionId(JsonElement row) =>
        row.TryGetProperty("transactionId", out var value) && value.ValueKind is not JsonValueKind.Null &&
        (value.ValueKind != JsonValueKind.String || value.GetString() is { Length: > 0 });

    private static int InboxSystemTradeSubtype(int subType, string title) => title switch
    {
        "订单超时自动取消" or "订单超时未发货已取消" => 7,
        _ when subType is >= 1 and <= 10 => subType,
        "新的购买申请" or "新的出售申请" => 1,
        "订单已同意" => 2,
        "订单已取消" => 3,
        "订单已发货" => 4,
        "交易已完成" => 5,
        "您收到了新的订单评价" => 6,
        "订单超时已取消" => 7,
        "新的物品交换申请" => 8,
        _ => -1,
    };

    // 0.7.2 G8: SCM station messages (system / trade / chat fallback) for the StarBridge
    // notification center. Read and mark read only; deleting and sending stay on the SCM site.
    internal async Task<(object Data, ScmOAuthSession ActiveSession)> MarketplaceNoticesAsync(
        ScmOAuthSession session, JsonElement input, Func<bool> current, CancellationToken token, object? lifetimeGate = null,
        Action? onReadConfirmed = null)
    {
        lifetimeGate ??= _notificationTradeGate;
        if (input.ValueKind != JsonValueKind.Object || input.GetRawText().Length > 1024 ||
            input.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "operation" or "page" or "type" or "unread" or "id")))
            throw new AccountBridgeHostException("marketplace.invalid_request");
        var op = MarketplaceTradePolicy.Text(input, "operation") ?? "";
        if (op is not ("page" or "unread" or "read" or "readAll")) throw new AccountBridgeHostException("marketplace.invalid_request");
        var page = MarketplaceTradePolicy.Number(input, "page") ?? 1;
        var type = MarketplaceTradePolicy.Number(input, "type");
        if (page is < 1 or > 10000 || type is not (null or 0 or 1 or 2)) throw new AccountBridgeHostException("marketplace.invalid_request");
        var write = op is "read" or "readAll";
        if (write && !session.Capabilities.Contains("profile.write", StringComparer.Ordinal))
            throw new AccountBridgeHostException("marketplace.reauthorize_required");
        var active = await EnsureActiveSessionAsync(session, token);
        if (active.Subject != session.Subject || active.AuthorityId != session.AuthorityId || !current())
            throw new AccountBridgeHostException("marketplace.context_changed");
        if (!active.Capabilities.Contains(write ? "profile.write" : "profile.read", StringComparer.Ordinal))
            throw new AccountBridgeHostException("marketplace.reauthorize_required");
        var owner = active.AuthorityId + "\n" + active.Subject;
        Task<JsonElement> Send(HttpMethod method, string path, object? body = null) =>
            HallSendAsync(active, "marketplace-notices", op, method, "member/message/" + path, body, current, token);
        var typeQuery = type is { } t ? $"&type={t}" : "";

        switch (op)
        {
            case "page":
            {
                var scope = CaptureStationRead(owner, current, lifetimeGate);
                var unread = input.TryGetProperty("unread", out var u) && u.ValueKind == JsonValueKind.True ? "&isRead=false" : "";
                var data = await Send(HttpMethod.Get, $"page?pageNo={page}&pageSize=20{typeQuery}{unread}");
                if (data.ValueKind == JsonValueKind.Object && data.TryGetProperty("list", out var receipts) && receipts.ValueKind == JsonValueKind.Array)
                    RegisterStationPage(scope, receipts, current, lifetimeGate);
                return (new
                {
                    rows = data.ValueKind == JsonValueKind.Object && data.TryGetProperty("list", out var list) && list.ValueKind == JsonValueKind.Array
                        ? list.EnumerateArray().Take(50).Select(row => MarketplaceNotices.Notice(row, member => ChatPeerReference(owner, member))).ToArray() : [],
                    total = data.ValueKind == JsonValueKind.Object && data.TryGetProperty("total", out var total) && total.TryGetInt64(out var n) ? n : 0,
                }, active);
            }
            case "unread":
            {
                var data = await Send(HttpMethod.Get, "unread-count" + (type is { } only ? $"?type={only}" : ""));
                long Count(string key) => data.ValueKind == JsonValueKind.Object && data.TryGetProperty(key, out var v) && v.TryGetInt64(out var n) ? Math.Max(0, n) : 0;
                return (new { total = Count("total"), station = Count("stationUnreadCount"), chatFallback = Count("chatFallbackUnreadCount") }, active);
            }
            case "read":
            {
                var id = input.TryGetProperty("id", out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt64(out var n) && n > 0 ? n
                    : throw new AccountBridgeHostException("marketplace.invalid_request");
                var scope = CaptureStationRead(owner, current, lifetimeGate);
                var data = await Send(HttpMethod.Put, "mark-read", new { id });
                if (data.ValueKind == JsonValueKind.True)
                {
                    onReadConfirmed?.Invoke();
                    ConfirmStationRead(scope, id, current, lifetimeGate);
                }
                return (new { confirmed = data.ValueKind == JsonValueKind.True }, active);
            }
            default:
            {
                var scope = CaptureStationRead(owner, current, lifetimeGate, type, all: true);
                try
                {
                    var data = await Send(HttpMethod.Put, "mark-all-read" + (type is { } only ? $"?type={only}" : ""));
                    if (data.ValueKind == JsonValueKind.True)
                    {
                        onReadConfirmed?.Invoke();
                        ConfirmStationRead(scope, null, current, lifetimeGate);
                    }
                    return (new { confirmed = data.ValueKind == JsonValueKind.True }, active);
                }
                finally { FinishStationRead(scope); }
            }
        }
    }
}
