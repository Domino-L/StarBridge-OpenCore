using System.Globalization;
using System.Net;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static class NotificationInboxScmMessagesTests
{
    private static void Check(bool condition, string message)
    { if (!condition) throw new Exception(message); }

    internal static async Task Run()
    {
        await Merge();
        await Build128History();
        await Build128Fix3LegacyShape();
        await Build128Fix3HistoryRestartsOnInsertion();
        await Build128Fix3ExposesHistoryLimit();
        await Build128Fix3ShortRelayReceipt();
        await TradeProjection();
        await StructuredTradeBodies();
        await TradeRedactionBoundaries();
        await TradeBridgeReferences();
        await Failures();
        await Marks();
        await Leases();
        await PushCacheAndReceipts();
        await PollFallback();
        await NotificationInboxReadBoundaryTests.Run();
    }

    private static async Task Build128History()
    {
        using var f = new Fixture();
        f.Scm.Many = true;
        var recent = await f.ReadPayload(new { schemaVersion = 1, includeSources = true }); // BUILD128 FIX3
        var recentScm = recent.GetProperty("sources").GetProperty("scm");
        Check(recentScm.GetProperty("count").GetInt32() == 50 && recentScm.GetProperty("hasMore").GetBoolean(),
            "BUILD128: the first page offers more SCM notices");
        var history = await f.ReadPayload(new { schemaVersion = 1, includeSources = true, scmPage = 2,
            scmSnapshot = recentScm.GetProperty("snapshot").GetString() }); // BUILD128 FIX3
        var sources = history.GetProperty("sources");
        Check(sources.GetProperty("scm").GetProperty("page").GetInt32() == 2 && // BUILD128 FIX3
            sources.GetProperty("scm").GetProperty("count").GetInt32() == 60 &&
            !sources.GetProperty("scm").GetProperty("hasMore").GetBoolean(),
            "BUILD128: the second page is merged with the first");
        f.Scm.Failure = "503";
        var partial = await f.ReadPayload(new { schemaVersion = 1, includeSources = true }); // BUILD128 FIX3
        Check(!partial.GetProperty("sources").GetProperty("scm").GetProperty("ok").GetBoolean() &&
            partial.GetProperty("sources").GetProperty("relay").GetProperty("count").GetInt32() == 1 &&
            partial.GetProperty("items").GetArrayLength() == 1,
            "BUILD128: SCM failure still returns the relay notice and partial source status");
    }

    private static async Task Build128Fix3LegacyShape()
    {
        using var f = new Fixture();
        var oldKeys = new[] { "items", "schemaVersion", "scmPushHealthy", "unreadCount", "updatedAt" };
        foreach (var hallReady in new[] { false, true })
        {
            if (hallReady)
                typeof(ScmAccountBridgeHost).GetMethod("ConfirmHallSubscription", BindingFlags.Instance | BindingFlags.NonPublic)!
                    .Invoke(f.Host, ["inbox"]);
            foreach (var request in new object[] { new { schemaVersion = 1 }, new { schemaVersion = 1, allowScmCache = true } })
            {
                var old = await f.ReadPayload(request);
                Check(old.EnumerateObject().Select(field => field.Name).Order(StringComparer.Ordinal).SequenceEqual(oldKeys),
                    "0.7.3 receives exactly its original fields even with Hall ready or cache allowed");
            }
        }
        var modern = await f.ReadPayload(new { schemaVersion = 1, includeSources = true });
        Check(modern.GetProperty("hallInboxReady").GetBoolean() && modern.TryGetProperty("sources", out _),
            "The same Hall connection reports health and sources after explicit negotiation");
        Console.WriteLine("PASS BUILD128 FIX3 legacy shape and explicit inbox negotiation");
    }

    private static async Task Build128Fix3HistoryRestartsOnInsertion()
    {
        using var f = new Fixture();
        f.Scm.Many = true;
        var first = await f.ReadPayload(new { schemaVersion = 1, includeSources = true });
        var firstSnapshot = first.GetProperty("sources").GetProperty("scm").GetProperty("snapshot").GetString();
        f.Scm.InsertAfterSecondPage = true;
        var retry = await f.ReadPayload(new { schemaVersion = 1, includeSources = true, scmPage = 2,
            scmSnapshot = firstSnapshot, allowScmCache = true });
        var restart = retry.GetProperty("sources").GetProperty("scm");
        Check(restart.GetProperty("page").GetInt32() == 1 && !restart.GetProperty("snapshot").ValueEquals(firstSnapshot) &&
            restart.GetProperty("count").GetInt32() == 50 && restart.GetProperty("hasMore").GetBoolean(),
            "A head insertion during a load-more read restarts the snapshot without publishing a shifted merge");
        var extended = await f.ReadPayload(new { schemaVersion = 1, includeSources = true, scmPage = 2,
            scmSnapshot = restart.GetProperty("snapshot").GetString() });
        var rows = extended.GetProperty("items").EnumerateArray().ToArray();
        Check(rows.Length == 62 && rows.Select(row => row.GetProperty("eventKey").GetString()).Distinct().Count() == 62 &&
            !extended.GetProperty("sources").GetProperty("scm").GetProperty("hasMore").GetBoolean(),
            "Extending the new snapshot returns all 61 SCM notices and the relay notice exactly once");
        Console.WriteLine("PASS BUILD128 FIX3 cursor restarts on head insertion");
    }

    private static async Task Build128Fix3ExposesHistoryLimit()
    {
        using var f = new Fixture();
        const int total = 4901;
        f.Scm.HistoryCount = total;
        // Seed a validated 97-page cursor so the test exercises the real boundary
        // without rendering every intermediate projection.
        var historyField = typeof(ScmAccountBridgeHost).GetField("_inboxHistory", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var previousPages = Enumerable.Range(0, 97).Select(index => (
            string.Join(",", Enumerable.Range(index * 50 + 1, 50)), (long?)total)).ToArray();
        var snapshot = Guid.NewGuid().ToString("N");
        historyField.SetValue(f.Host, Activator.CreateInstance(historyField.FieldType,
            f.Host.CurrentContext!, f.Host.Generation, snapshot, previousPages));
        var response = await f.ReadPayload(new { schemaVersion = 1, includeSources = true, scmPage = 98, scmSnapshot = snapshot });
        var scm = response.GetProperty("sources").GetProperty("scm");
        Check(scm.GetProperty("page").GetInt32() == 98 && scm.GetProperty("count").GetInt32() == 4900 &&
            scm.GetProperty("historyLimit").GetBoolean() && !scm.GetProperty("hasMore").GetBoolean(),
            "Page 98 distinguishes the local history cap from exhaustion of upstream history");
        Console.WriteLine("PASS BUILD128 FIX3 history limit is exposed on page 98");
    }

    private static async Task Build128Fix3ShortRelayReceipt()
    {
        using var f = new Fixture();
        f.Scm.CustomRows = [];
        f.Relay.ShortReceipt = true;
        var time = DateTimeOffset.UnixEpoch.AddDays(1);
        f.Relay.CustomRows = [
            new("relay-first", "system", "normal", "First", "", time, null, "", "", null, "", ""),
            new("relay-second", "system", "normal", "Second", "", time, null, "", "", null, "", "")
        ];
        var rows = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        var result = BridgePayload.From(await f.Host.MarkNotificationInboxReadAsync(f.Host.CurrentContext!,
            BridgePayload.From(new { schemaVersion = 1, references = rows.Select(Reference).ToArray(), includeResults = true }), default));
        var receipts = result.GetProperty("results").EnumerateArray().ToArray();
        Check(!result.GetProperty("confirmed").GetBoolean() && f.Relay.Writes == 1 && f.Relay.Reads == 2 &&
            receipts[0].GetProperty("confirmed").GetBoolean() && !receipts[1].GetProperty("confirmed").GetBoolean(),
            "A short Relay receipt is reconciled per row with a single authoritative read and no replay");
        Console.WriteLine("PASS BUILD128 FIX3 short Relay receipt reconciles per item");
    }

    private static async Task TradeProjection()
    {
        using var f = new Fixture();
        const string contact = "pilot@example.invalid，QQ 12345678，306-555-0123";
        const string requestTail = "，交易编号：TX-BODY，联系方式：" + contact + "，请及时处理。";
        const string details = "；PilotHandle，Aurora，数量：27，金额：1250000.50，交易编号：TX-BODY，联系方式：" + contact;
        const string request = "有新的交易申请，打开交易单查看。";
        const string cancelled = "交易已取消，打开交易单查看。";
        const string completed = "交易已完成，打开交易单查看。";
        const string timedOut = "交易已超时取消，打开交易单查看。";
        const string barter = "有新的物品交换申请，打开交易单查看。";
        const string reminder = "有交易待确认收货，打开交易单查看。";
        (int Type, int SubType, string Title, string Content, string Body, string? Top, string? Nested, string? Number)[] samples =
        [
            (1, 1, "新的购买申请", "用户 PilotHandle 申请购买您的Aurora；交易编号：TX-EXTRA，数量：27，金额：1250000.50" +
                requestTail, request, null, null, null),
            (1, 1, "新的出售申请", "用户 PilotHandle 申请向您出售Aurora, 联系方式：pilot@example.invalid，数量：27，金额：1250000.50" +
                requestTail, request, "TX-ROW", "TX-NESTED", "TX-ROW"),
            (1, 2, "订单已同意", "收购者 PilotHandle 已同意您的交易申请Aurora，数量：27" + details,
                "交易申请已被同意，打开交易单查看。", null, null, null),
            (1, 3, "订单已取消", "订单Aurora已被取消，数量：27。" + details, cancelled, null, null, null),
            (1, 4, "订单已发货", "卖家 PilotHandle 已发货Aurora，数量：27" + details,
                "对方已发货，打开交易单确认收货。", null, null, null),
            (1, 5, "交易已完成", "买家 PilotHandle 已确认收货Aurora，数量：27，交易已完成！" + details, completed, null, null, null),
            (1, 6, "您收到了新的订单评价", "用户 PilotHandle 对您的订单物品【Aurora；联系方式：" + contact +
                ", 数量：27，金额：1250000.50；交易编号：TX-BODY】",
                "有新的交易评价，打开交易单查看。", null, null, null),
            (1, 7, "订单超时已取消", "订单Aurora因买家 PilotHandle 超时未收货已被系统自动取消" + details, timedOut, null, null, null),
            (0, 0, "订单超时自动取消", "您的订单Aurora因超时未收货已被系统自动取消" + details, timedOut, null, null, null),
            (0, 0, "订单超时未发货已取消", "您的订单Aurora因超时未发货已被系统自动取消" + details, timedOut, null, null, null),
            (1, 8, "新的物品交换申请", "用户 PilotHandle 申请与您交换物品：Aurora；数量：27；金额：1250000.50" +
                requestTail, barter, "invalid top", "TX-NESTED", "TX-NESTED"),
            (1, 9, "交易已完成", "您已确认收货Aurora，数量：27，交易已完成！" + details, completed, null, null, null),
            (1, 10, "订单已取消", "订单Aurora已被取消，数量：27。" + details, cancelled, null, null, null),
            (0, 0, "收货提醒", "您的订单Aurora已发货超过1小时，剩余收货时间：27小时。" + details, reminder, "TX-ROW", null, "TX-ROW"),
        ];
        f.Scm.CustomRows = samples.Select((sample, i) => (object)new
        {
            id = 30 + i, type = sample.Type, subType = sample.SubType, title = sample.Title, content = sample.Content,
            transactionId = sample.Top, orderInfo = new { transactionId = sample.Nested },
            isRead = false, createTime = 1760000000000L
        }).ToArray();

        var items = await f.OAuth.ReadNotificationMessagesAsync(f.HostFixtureSession, () => true, default);
        Check(items.Length == samples.Length, "All SCM trade subtypes enter the inbox");
        for (var i = 0; i < samples.Length; i++)
        {
            var item = items[i];
            var sample = samples[i];
            Check(item.Title == sample.Title && item.Body == sample.Body, $"SCM trade sample {i} uses the exact allowlisted title and fixed body");
            Check(item.Category == "trade" && item.ActionTarget == "marketplace_trade", $"SCM trade sample {i} uses the trade route");
            Check(ResolvedNumber(f, item) == sample.Number, $"SCM trade sample {i} resolves only the selected structured number");
            foreach (var value in new[] { "PilotHandle", "Aurora", "27", "1250000.50", "pilot@example.invalid",
                "QQ", "12345678", "306-555-0123", "TX-BODY", "TX-EXTRA", "TX-ROW", "TX-NESTED" })
                Check(!item.Title.Contains(value, StringComparison.Ordinal) && !item.Body.Contains(value, StringComparison.Ordinal),
                    $"SCM trade sample {i} omits source value {value} from both display fields");
        }

        var reference = items[1].ActionEntityId!;
        Check(Regex.IsMatch(reference, @"\A[0-9a-f]{32}\z", RegexOptions.NonBacktracking), "Trade ref is opaque");
        var owner = OAuthPkceClient.ChatOwner(f.HostFixtureSession);
        try { f.OAuth.ResolveNotificationTradeReference(owner + "-other", reference); throw new Exception("Cross-account trade ref resolved"); }
        catch (AccountBridgeHostException e) when (e.Code == "marketplace.state_changed") { }
    }

    private static async Task StructuredTradeBodies()
    {
        using var f = new Fixture();
        var order = new { traderName = "星港飞行员", productName = "量子核心", quantity = 27, amount = 1250000L };
        var barter = new
        {
            order.traderName, order.productName, order.quantity, order.amount,
            providedItems = new[] { new { name = "曜石" }, new { name = "钛矿" },
                new { name = "纯碳" }, new { name = "蓝晶" } },
            wantedItems = new[] { new { name = "护盾" } }
        };
        var sixtyEmoji = string.Concat(Enumerable.Repeat("🚀", 60));
        var clippedEmoji = sixtyEmoji[..^2] + "…";
        (int Type, int SubType, string Title, object? Order, string Body)[] samples =
        [
            (1, 1, "新的购买申请", order, "星港飞行员 申请购买 量子核心 ×27，金额 1,250,000 UEC。"),
            (1, 1, "新的出售申请", order, "星港飞行员 申请向你出售 量子核心 ×27，金额 1,250,000 UEC。"),
            (1, 1, "其他申请", order, "星港飞行员 发起了交易申请：量子核心 ×27。"),
            (1, 2, "订单已同意", order, "星港飞行员 已同意交易：量子核心 ×27。"),
            (1, 3, "订单已取消", order, "交易已取消：量子核心 ×27。"),
            (1, 4, "订单已发货", order, "星港飞行员 已发货：量子核心 ×27，请确认收货。"),
            (1, 5, "交易已完成", order, "交易已完成：量子核心 ×27。"),
            (1, 6, "您收到了新的订单评价", order, "星港飞行员 给你留了评价 · 量子核心。"),
            (1, 7, "订单超时已取消", order, "交易已超时取消：量子核心 ×27。"),
            (1, 8, "新的物品交换申请", barter, "星港飞行员 申请用 护盾 交换你的 曜石、钛矿、纯碳（共 4 件）。"),
            (1, 9, "交易已完成", order, "交易已完成：量子核心 ×27。"),
            (1, 10, "订单已取消", order, "交易已取消：量子核心 ×27。"),
            (0, 0, "收货提醒", order, "请确认收货：量子核心 ×27。"),
            (0, 0, "订单超时自动取消", order, "交易已超时取消：量子核心 ×27。"),
            (0, 0, "订单超时未发货已取消", order, "交易已超时取消：量子核心 ×27。"),
            (2, 0, "", order, "星港飞行员 发来了交易私信。"),
            (2, 0, "", new { order.productName }, "有新的交易私信，打开交易消息查看。"),
            (1, 1, "新的购买申请", new { order.productName, order.quantity, order.amount },
                "有人申请购买 量子核心 ×27，金额 1,250,000 UEC。"),
            (1, 1, "新的购买申请", new { order.traderName, order.productName, order.amount },
                "星港飞行员 申请购买 量子核心，金额 1,250,000 UEC。"),
            (1, 1, "新的购买申请", new { order.traderName, order.productName, order.quantity },
                "星港飞行员 申请购买 量子核心 ×27。"),
            (1, 1, "新的出售申请", new { order.traderName, order.quantity, amount = 0 },
                "星港飞行员 申请向你出售 物品 ×27，金额 0 UEC。"),
            (1, 1, "新的购买申请", new { order.quantity, order.amount }, "有新的交易申请，打开交易单查看。"),
            (1, 1, "新的购买申请", new { }, "有新的交易申请，打开交易单查看。"),
            (1, 4, "订单已发货", new { order.productName, quantity = 1000000 },
                "交易已发货：量子核心，请确认收货。"),
            (1, 1, "新的购买申请", new { order.productName, quantity = 0, amount = -1 },
                "有人申请购买 量子核心。"),
            (1, 1, "新的购买申请", new { order.productName, quantity = 2.5m, amount = 1.25m },
                "有人申请购买 量子核心。"),
            (1, 1, "新的购买申请", new { order.productName, quantity = 999999, amount = long.MaxValue },
                "有人申请购买 量子核心 ×999999，金额 9,223,372,036,854,775,807 UEC。"),
            (1, 6, "", new { traderName = "微\u200B信\u0007QQ12345🚀", productName = "量子\u202E核心" },
                "微信QQ12345🚀 给你留了评价 · 量子核心。"),
            (1, 6, "", new { traderName = sixtyEmoji, order.productName },
                sixtyEmoji + " 给你留了评价 · 量子核心。"),
            (1, 6, "", new { traderName = sixtyEmoji + "🚀", order.productName },
                clippedEmoji + " 给你留了评价 · 量子核心。"),
            (1, 6, "", new { traderName = new string('甲', 59) + "e\u0301尾", order.productName },
                new string('甲', 59) + "… 给你留了评价 · 量子核心。"),
            (1, 1, "新的购买申请", new
            {
                traderName = "星港 tx-000042 TX-NEST\u200BED 882288",
                productName = "量子 ord-090 771177 993399", transactionId = "TX-NESTED",
                orderNumber = "ORD-090", traderId = 993399, quantity = 42, amount = 90
            }, "星港 … … … 申请购买 量子 … … …。"),
            (1, 1, "新的出售申请", new { order.productName, quantity = 882288, amount = 771177 },
                "有人申请向你出售 量子核心。"),
            (1, 8, "", new { order.traderName, wantedItems = barter.wantedItems }, "星港飞行员 申请用 护盾 交换。"),
            (1, 8, "", new { order.traderName, providedItems = barter.providedItems },
                "星港飞行员 申请交换你的 曜石、钛矿、纯碳（共 4 件）。"),
            // An item count equal to a known identifier is dropped like quantity and amount.
            (1, 8, "", new { order.traderName, providedItems = barter.providedItems, traderId = 4 },
                "星港飞行员 申请交换你的 曜石、钛矿、纯碳。"),
            // SCM serializes large Long values as strings.
            (1, 1, "新的购买申请", new { order.productName, amount = "9007199254740993" },
                "有人申请购买 量子核心，金额 9,007,199,254,740,993 UEC。"),
            (1, 8, "", new { traderName = sixtyEmoji, productName = sixtyEmoji,
                wantedItems = new[] { new { name = new string('盾', 59) } } },
                string.Concat(Enumerable.Repeat("🚀", 34)) + "… 申请用 " + new string('盾', 59) + " 交换你的 " +
                string.Concat(Enumerable.Repeat("🚀", 29)) + "…。"),
        ];
        const string content = "另一个用户 GhostPilot：微信 ExternalContact，QQ 55667788，编号 CONTENT-REF";
        f.Scm.CustomRows = samples.Select((sample, i) => (object)new
        {
            id = 200 + i, type = sample.Type, subType = sample.SubType, title = sample.Title,
            content, orderInfo = sample.Order, transactionId = "TX-000042", userId = 882288, senderId = 771177,
            isRead = false, createTime = 1760000000000L
        }).ToArray();

        var items = await f.OAuth.ReadNotificationMessagesAsync(f.HostFixtureSession, () => true, default);
        Check(items.Length == samples.Length, "All structured trade fixtures enter the inbox");
        for (var i = 0; i < items.Length; i++)
        {
            var body = items[i].Body;
            Check(body == samples[i].Body, $"Structured trade body {i}: expected '{samples[i].Body}', got '{body}'");
            Check(body.Length <= 200, $"Structured trade body {i} fits the display limit");
            foreach (var value in new[] { "GhostPilot", "ExternalContact", "55667788", "CONTENT-REF" })
                Check(!body.Contains(value, StringComparison.Ordinal), $"Structured trade body {i} omits content value {value}");
        }
    }

    private static async Task TradeRedactionBoundaries()
    {
        using var f = new Fixture();
        const string generic = "交易有新动态，打开交易单查看详情。";
        const string shipment = "对方已发货，打开交易单确认收货。";
        const string contact = "PilotHandle Aurora 27 1250000.50 pilot@example.invalid QQ 12345678 306-555-0123 TX-BODY";
        const string request = "用户 PilotHandle 申请购买您的Aurora，数量：123456789，金额：1250000.50，交易编号：TX-BODY" +
            "，联系方式：306-555-0123，交易编号：TX-EXTRA，请及时处理。";
        (int Type, int SubType, string Title, string Content, object? Top, object? Order,
            string ExpectedTitle, string Body, string? Number)[] samples =
        [
            (0, 0, "收货提醒 pilot_handle", "备注 pilot_handle", null, null, "交易提醒", generic, null),
            (0, 0, "系统消息", contact, null, new { transactionId = "TX-NESTED" }, "交易提醒", generic, "TX-NESTED"),
            (0, 0, "系统消息", "订单处理结果 " + contact, null, null, "交易提醒", generic, null),
            (0, 0, "系统消息", contact, "TX-ROW", null, "交易提醒", generic, "TX-ROW"),
            (0, 0, "系统消息", contact, 123456789, null, "交易提醒", generic, null),
            (0, 4, "系统消息 pilot_handle", contact, null, null, "交易提醒", shipment, null),
            (0, 0, "社区公告", "维护已结束。", "", null, "社区公告", "维护已结束。", null),
            (2, 1, "私信 pilot_handle", contact, "TX-ROW", new { transactionId = "TX-NESTED" },
                "交易私信", "有新的交易私信，打开交易消息查看。", null),
            (1, 99, "pilot_handle", contact, null, null, "交易提醒", generic, null),
            (1, 4, " 订单已发货", contact, null, null, "对方已发货", shipment, null),
            (1, 4, "订单已\u200B发货", contact, null, null, "对方已发货", shipment, null),
            (1, 4, "订单已发货" + new string(' ', 4096), new string('B', 21000), null, null, "对方已发货", shipment, null),
            // Final check P2: zero-width characters and Unicode spaces never hide a trade notice.
            (0, 0, "　新的购买申请　", "卖家 PilotHandle 已发​货 Aurora", null, null, "交易提醒",
                "有新的交易申请，打开交易单查看。", null),
            (0, 0, "系统​消息", "卖家 PilotHandle 已 发 货 Aurora", null, null, "交易提醒", generic, null),
            (0, 0, "系统消息", "PilotHandle 交﻿易 Aurora", null, null, "交易提醒", generic, null),
            (1, 1, "", request, null, null, "新的购买申请", "有新的交易申请，打开交易单查看。", null),
            (1, 1, "", request, "123456789", null, "新的购买申请", "有新的交易申请，打开交易单查看。", "123456789"),
        ];
        f.Scm.CustomRows = samples.Select((sample, i) => (object)new
        {
            id = 100 + i, type = sample.Type, subType = sample.SubType, title = sample.Title, content = sample.Content,
            transactionId = sample.Top, orderInfo = sample.Order, isRead = false, createTime = 1760000000000L
        }).ToArray();
        var items = await f.OAuth.ReadNotificationMessagesAsync(f.HostFixtureSession, () => true, default);
        Check(items.Length == samples.Length, "All boundary fixtures enter the inbox");
        for (var i = 0; i < samples.Length; i++)
        {
            var item = items[i];
            var sample = samples[i];
            Check(item.Title == sample.ExpectedTitle && item.Body == sample.Body, $"SCM boundary sample {i} uses the expected copy");
            Check(ResolvedNumber(f, item) == sample.Number, $"SCM boundary sample {i} resolves only a trusted number");
            Check(!item.Title.Contains("pilot_handle", StringComparison.Ordinal) && !item.Body.Contains("pilot_handle", StringComparison.Ordinal),
                $"SCM boundary sample {i} omits the unapproved handle");
        }
        var chat = items.Single(item => item.Category == "tradeChat");
        Check(chat.ActionTarget == "marketplace_chat" && chat.ActionEntityId is null, "Trade chat opens the message list without an entity reference");
        var system = items.Single(item => item.Category == "system");
        Check(system.Title == "社区公告" && system.ActionTarget == "" && system.ActionEntityId is null, "Pure system notices keep the system projection");
        Check(items.Count(item => item.Category == "trade" && item.ActionTarget == "marketplace_trade") == samples.Length - 2,
            "Every trade signal routes to the trading hall");
    }

    private static string? ResolvedNumber(Fixture fixture, NotificationItemContract item) =>
        item.ActionEntityId is { } reference
            ? fixture.OAuth.ResolveNotificationTradeReference(OAuthPkceClient.ChatOwner(fixture.HostFixtureSession), reference)
            : null;

    private static async Task TradeBridgeReferences()
    {
        using var f = new Fixture();
        object[] scmRows =
        [
            new { id = 31, type = 1, subType = 6, title = "您收到了新的订单评价", transactionId = "TX-STRUCTURED",
                orderInfo = new { traderName = "星港飞行员", productName = "量子核心" },
                isRead = false, createTime = 1760000000000L },
            new { id = 32, type = 1, subType = 1, title = "新的购买申请",
                content = "用户 Pilot 申请购买您的Aurora，数量：2，金额：40，交易编号：TX-BODY，联系方式：306-555-0123，请及时处理。",
                isRead = false, createTime = 1760000000000L },
        ];
        var time = DateTimeOffset.FromUnixTimeMilliseconds(1760000000002);
        NotificationItemContract[] relayRows =
        [
            new("relay-number", "trade", "normal", "Relay with number", "Body", time, null, "", "marketplace_trade", "TX-RAW", "system", "test"),
            new("relay-shaped", "trade", "normal", "Relay claiming SCM", "Body", time, null, "", "marketplace_trade", new string('a', 32), "scm", "test"),
        ];
        f.Scm.CustomRows = scmRows;
        f.Relay.CustomRows = relayRows;
        AssertTradeBridgeReferences(await f.Read());
        AssertTradeBridgeReferences(await OrganizationActivitiesBridgeTests.ReadTradeBridgeInboxAsync(scmRows, relayRows));
    }

    private static void AssertTradeBridgeReferences(JsonElement payload)
    {
        var rows = payload.GetProperty("items").EnumerateArray().ToDictionary(x => x.GetProperty("title").GetString()!);
        Check(rows["您收到了新的订单评价"].TryGetProperty("actionEntityId", out var entity) &&
            Regex.IsMatch(entity.GetString()!, @"\A[0-9a-f]{32}\z", RegexOptions.NonBacktracking), "Host-generated reference crosses the bridge");
        Check(rows["您收到了新的订单评价"].GetProperty("body").GetString() == "星港飞行员 给你留了评价 · 量子核心。",
            "The bridge delivers the structured trade body");
        Check(rows["新的购买申请"].GetProperty("body").GetString() == "有新的交易申请，打开交易单查看。",
            "The bridge delivers the fixed body for a trade with only a number in its SCM content");
        foreach (var title in new[] { "新的购买申请", "Relay with number", "Relay claiming SCM" })
            Check(!rows[title].TryGetProperty("actionEntityId", out _), $"Trade reference field is omitted for {title}");
    }

    private static async Task Merge()
    {
        using var f = new Fixture();
        var first = await f.Read();
        var items = first.GetProperty("items").EnumerateArray().ToArray();
        Check(items.Length == 5, "merge includes relay plus SCM, excludes friend chat");
        Check(first.GetProperty("unreadCount").GetInt32() == items.Count(x => !x.GetProperty("read").GetBoolean()), "unread count matches merged rows");
        var times = items.Select(x => x.GetProperty("createdAt").GetDateTimeOffset()).ToArray();
        Check(times.SequenceEqual(times.OrderDescending()), "merged timestamps descend");
        var trade = items.Single(x => x.GetProperty("category").GetString() == "trade");
        Check(trade.GetProperty("priority").GetString() == "action_required" && trade.GetProperty("actionTarget").GetString() == "marketplace_trade", "trade action mapping");
        // The bridge passes the opaque trade reference through (never the trade number).
        Check(trade.TryGetProperty("actionEntityId", out var entity) && entity.GetString() is { Length: 32 } opaque &&
              opaque.All(char.IsAsciiHexDigit) && !trade.GetRawText().Contains("TXN-private-123"),
            "trade notice carries its opaque trade reference to Flutter");
        Check(trade.GetProperty("title").GetString() == "对方已发货" &&
            trade.GetProperty("body").GetString() == "对方已发货，打开交易单确认收货。", "Oversize trade text uses the same fixed copy");
        var chat = items.Single(x => x.GetProperty("category").GetString() == "tradeChat");
        Check(chat.GetProperty("actionTarget").GetString() == "marketplace_chat" && chat.GetProperty("priority").GetString() == "normal", "chat mapping");
        Check(chat.GetProperty("title").GetString() == "交易私信" &&
            chat.GetProperty("body").GetString() == "有新的交易私信，打开交易消息查看。", "Trade chat has fixed display text");
        Check(!chat.TryGetProperty("actionEntityId", out _), "only trade notices carry an entity reference");
        Check(items.All(x => Regex.IsMatch(x.GetProperty("reference").GetString()!, @"\A[0-9a-f]{32}\z", RegexOptions.NonBacktracking) && x.GetProperty("isAvailable").GetBoolean()), "opaque reference shape and availability");
        var wire = first.GetRawText();
        Check(!wire.Contains("987654321") && !wire.Contains("876543219") && !wire.Contains("private-product") && !wire.Contains("senderId") && !wire.Contains("scm:"), "private identifiers and product URLs never projected");
        var expected = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(JsonSerializer.Serialize(f.Host.CurrentContext) + "\nscm:11"))).ToLowerInvariant();
        Check(trade.GetProperty("eventKey").GetString() == expected, "SCM event key uses context and prefixed id");
        var again = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        Check(!items.Select(Reference).Intersect(again.Select(Reference)).Any(), "each read issues fresh references");
        Check(items.Select(x => x.GetProperty("eventKey").GetString()).SequenceEqual(again.Select(x => x.GetProperty("eventKey").GetString())), "event keys stable across reads");
        Check(f.Scm.Reads == 2 && f.Scm.LastQuery == "?pageNo=1&pageSize=50", "only page one with fifty rows");
        f.Scm.Many = true;
        Check((await f.Read()).GetProperty("items").GetArrayLength() == 51, "at most fifty SCM rows");
        foreach (var subtype in new[] { 1, 2, 4, 6, 7 })
        {
            f.Scm.Many = false; f.Scm.Subtype = subtype;
            var row = (await f.Read()).GetProperty("items").EnumerateArray().Single(x => x.GetProperty("category").GetString() == "trade");
            Check(row.GetProperty("priority").GetString() == (subtype is 1 or 4 or 6 ? "action_required" : "normal"), "trade subtype priority");
        }
        Console.WriteLine("PASS CX04 merge, sort, unread count, bounded private projection, references and event keys");
    }

    private static async Task Failures()
    {
        foreach (var mode in new[] { "401", "403", "404", "timeout", "malformed" })
        {
            using var f = new Fixture(); f.Scm.Failure = mode;
            var result = await f.Read();
            Check(result.GetProperty("items").GetArrayLength() == 1 && result.GetProperty("unreadCount").GetInt32() == 1, "SCM " + mode + " degrades to relay");
        }
        using var noScope = new Fixture([]);
        Check((await noScope.Read()).GetProperty("items").GetArrayLength() == 1 && noScope.Scm.Reads == 0, "no profile.read means no SCM request");
        using var cancelled = new Fixture();
        using var cts = new CancellationTokenSource(); cts.Cancel();
        try { await cancelled.Host.ReadNotificationInboxAsync(cancelled.Host.CurrentContext!, BridgePayload.From(new { schemaVersion = 1 }), cts.Token); throw new Exception("cancellation swallowed"); }
        catch (OperationCanceledException) { }
        Console.WriteLine("PASS CX04 read failure fallback, scope and caller cancellation");
    }

    internal static async Task PausedInboxKeepsScmReads()
    {
        using var f = new Fixture();
        var previous = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        var policy = StarBridge.HostRuntime.RelayServicePolicy.Current;
        try
        {
            policy.Apply(FlutterServiceStatusTests.Modes("paused"));
            var receipt = BridgePayload.From(await f.Host.MarkNotificationInboxReadAsync(f.Host.CurrentContext!,
                BridgePayload.From(new { schemaVersion = 1, references = previous.Select(Reference).ToArray(),
                    includeResults = true }), default));
            var results = receipt.GetProperty("results").EnumerateArray().ToArray();
            Check(results.Count(row => row.TryGetProperty("localOnly", out var local) &&
                    local.ValueKind == JsonValueKind.True && !row.GetProperty("confirmed").GetBoolean()) == 1 &&
                results.Count(row => row.GetProperty("confirmed").GetBoolean()) == 4 &&
                f.Relay.Writes == 0 && f.Scm.Writes == 4, "old mixed lease distinguishes local and remote reads");
            var page = await f.ReadPayload(new { schemaVersion = 1, includeSources = true });
            var sources = page.GetProperty("sources");
            var rows = page.GetProperty("items").EnumerateArray().ToArray();
            Check(sources.GetProperty("relay").GetProperty("mode").GetString() == "paused" &&
                sources.GetProperty("scm").GetProperty("ok").GetBoolean() && rows.Length == 4 &&
                (await f.Mark(rows)).GetProperty("confirmed").GetBoolean() &&
                f.Relay.Reads == 1 && f.Relay.Writes == 0, "only the pre-pause read reached relay");
        }
        finally { policy.Apply(FlutterServiceStatusTests.Modes("normal")); }
    }

    private static async Task Marks()
    {
        using var f = new Fixture();
        var rows = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        Check((await f.Mark(rows)).GetProperty("confirmed").GetBoolean(), "mixed marks confirmed");
        Check(f.Relay.Marked.SequenceEqual(new[] { "relay-one" }) && f.Scm.Marked.Order().SequenceEqual(new long[] { 11, 12, 13, 14 }), "marks routed to their owners");
        foreach (var mode in new[] { "403", "timeout", "false" })
        {
            using var failed = new Fixture();
            var all = (await failed.Read()).GetProperty("items").EnumerateArray().ToArray();
            failed.Scm.Failure = mode;
            Check(!(await failed.Mark(all)).GetProperty("confirmed").GetBoolean() && failed.Scm.Writes == 1, "SCM write failure not confirmed or retried: " + mode);
        }
        using var readOnly = new Fixture(["profile.read"]);
        var readOnlyRows = (await readOnly.Read()).GetProperty("items").EnumerateArray().ToArray();
        Check(!(await readOnly.Mark(readOnlyRows)).GetProperty("confirmed").GetBoolean() && readOnly.Scm.Writes == 0, "profile.write required");
        using var only = new Fixture();
        var scmOnly = (await only.Read()).GetProperty("items").EnumerateArray().Where(x => x.GetProperty("category").GetString() == "trade").ToArray();
        Check((await only.Mark(scmOnly)).GetProperty("confirmed").GetBoolean() && only.Relay.Writes == 0, "SCM-only marks skip relay");
        Console.WriteLine("PASS CX04 mixed marks, SCM-only marks, scope and no write retries");
    }

    private static async Task Leases()
    {
        using var f = new Fixture();
        var oldRows = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        await f.Read();
        await Reject(() => f.Mark(oldRows), "notificationInbox.invalid_request");
        var rows = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        var leaseField = typeof(ScmAccountBridgeHost).GetField("_inboxLease", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var lease = leaseField.GetValue(f.Host)!;
        lease.GetType().GetProperty("Expires")!.SetValue(lease, DateTimeOffset.UtcNow.AddMinutes(-1));
        await Reject(() => f.Mark(rows), "notificationInbox.stale");
        rows = (await f.Read()).GetProperty("items").EnumerateArray().ToArray();
        using var other = new Fixture(subject: "second-fixture");
        leaseField.SetValue(other.Host, leaseField.GetValue(f.Host));
        await Reject(() => other.Mark(rows), "notificationInbox.stale");
        Check(f.Scm.Writes == 0 && f.Relay.Writes == 0 && other.Scm.Writes == 0, "stale or cross-account leases never write");
        Console.WriteLine("PASS CX04 replaced, expired and cross-account leases reject writes");
    }

    private static async Task PushCacheAndReceipts()
    {
        using var f = new Fixture();
        using var runtime = new StarBridge.HostRuntime.AccountBridgeRuntime(f.Host);
        var events = new List<BridgeEnvelope>();
        runtime.EventReady += events.Add;
        void Push(bool healthy) => typeof(ScmAccountBridgeHost).GetMethod("ObserveInboxPush", BindingFlags.NonPublic | BindingFlags.Instance)!
            .Invoke(f.Host, [healthy]);
        await f.Read(true); await f.Read(true);
        Check(f.Scm.Reads == 2, "Unhealthy source reads SCM on every existing 60-second poll");
        Push(true);
        var first = await f.Read(true);
        await f.Read(true); await f.Read(true);
        Check(f.Scm.Reads == 3 && f.Relay.Reads == 5 && first.GetProperty("scmPushHealthy").GetBoolean(),
            "Acknowledged push caches only SCM; Relay is still read on each poll");
        var pageField = typeof(ScmAccountBridgeHost).GetField("_inboxScmPage", BindingFlags.NonPublic | BindingFlags.Instance)!;
        var page = pageField.GetValue(f.Host)!;
        page.GetType().GetProperty("ReadAt")!.SetValue(page, DateTimeOffset.UtcNow.AddSeconds(-301));
        await f.Read(true);
        Check(f.Scm.Reads == 4, "Healthy source still fetches page one after five minutes");
        Push(true); await f.Read(true);
        Check(f.Scm.Reads == 5, "Each new message or unread acknowledgement invalidates cached SCM page");
        Push(false); await f.Read(true); await f.Read(true);
        Check(f.Scm.Reads == 7, "Disconnect restores reading SCM on every poll immediately");
        var inboxEvents = events.Where(x => x.Name == "notificationInbox.changed").ToArray();
        Check(inboxEvents.Length == 3 && inboxEvents.All(x => x.SessionGeneration == f.Host.Generation &&
            x.Payload.EnumerateObject().Count() == 2 && x.Payload.GetProperty("schemaVersion").GetInt32() == 1),
            "Runtime publishes only schema and health, never source identifiers or message bodies");
        var stationOwner = OAuthPkceClient.ChatOwner(f.HostFixtureSession);
        var row = JsonSerializer.SerializeToElement(new { id = 11, type = 1, subType = 4, title = "Shipped", isRead = false });
        var trade = f.OAuth.ProjectTradeNotification(stationOwner, row)!;
        var observer = new StarBridge.HostRuntime.Notifications.TradeNotificationObserver();
        Check(observer.Observe(f.Host.CurrentContext!, f.Host.Generation, trade) is not null, "First live trade notice may alert");
        var read = await f.Read(true);
        Check(observer.Observe(f.Host.CurrentContext!, f.Host.Generation, trade) is null, "Inbox readback does not create a second trade alert for the same message id");
        var selected = read.GetProperty("items").EnumerateArray().Where(x => x.GetProperty("category").GetString() == "trade").ToArray();
        await f.Mark(selected);
        Check(!f.OAuth.StationNotificationUnread(stationOwner, trade) && f.OAuth.ProjectTradeNotification(stationOwner, row) is null,
            "Confirmed inbox read retires pending trade cards and suppresses a delayed duplicate push");
        Check(events.Any(x => x.Name == "marketplace.changed"), "Inbox mark also invalidates the existing marketplace reader");
        Check((await f.Read(true)).GetProperty("items").EnumerateArray().Single(x => x.GetProperty("category").GetString() == "trade").GetProperty("read").GetBoolean(),
            "Authoritative readback shows the same read state");
        var other = f.OAuth.ProjectTradeNotification("other-owner", row);
        Check(other is not null, "Receipt state cannot cross account owners");
        f.Scm.Failure = "false";
        var second = f.OAuth.ProjectTradeNotification(stationOwner, JsonSerializer.SerializeToElement(new { id = 15, type = 1, subType = 4 }))!;
        await f.Host.MarketplaceNoticesAsync(f.Host.CurrentContext!, BridgePayload.From(new { schemaVersion = 1, operation = "read", id = 15 }), default);
        Check(f.OAuth.StationNotificationUnread(stationOwner, second), "Unconfirmed marketplace mark cannot suppress unread trade alerts");
        f.Scm.Failure = null;
        await f.Host.MarketplaceNoticesAsync(f.Host.CurrentContext!, BridgePayload.From(new { schemaVersion = 1, operation = "read", id = 15 }), default);
        Check(!f.OAuth.StationNotificationUnread(stationOwner, second), "Marketplace mark uses the same confirmed receipt authority");
        Check(events.Count(x => x.Name == "notificationInbox.changed") == 5, "Confirmed marks from either surface invalidate inbox; failed marks do not");
        f.Scm.SensitiveText = true;
        var sanitized = (await f.Read(true)).GetRawText();
        Check(!sanitized.Contains("TXN-private-123") && !sanitized.Contains("987654321") && !sanitized.Contains("876543219"),
            "SCM members and transaction numbers embedded in display text never reach Flutter");
        using var manual = new Fixture();
        typeof(ScmAccountBridgeHost).GetMethod("ObserveInboxPush", BindingFlags.NonPublic | BindingFlags.Instance)!.Invoke(manual.Host, [true]);
        await manual.Read(true); await manual.Read(true);
        Check(manual.Scm.Reads == 1, "Passive healthy polls may reuse SCM");
        await manual.Read();
        Check(manual.Scm.Reads == 2, "Manual refresh bypasses the healthy cache immediately");
        Console.WriteLine("PASS CX-L06 healthy five-minute SCM cache, unchanged Relay polls, bidirectional receipts and message-id dedup");
    }

    private static async Task Reject(Func<Task<JsonElement>> call, string code)
    {
        try { await call(); throw new Exception("invalid lease accepted"); }
        catch (AccountBridgeHostException e) when (e.Code == code) { }
    }
    // Hotfix 10-29: the relay socket carries no station pushes, so the existing 60-second inbox read
    // raises trade cards for new unread trade station messages. First read is history only.
    private static async Task PollFallback()
    {
        CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("zh-CN");
        using var f = new Fixture();
        using var desktop = new PollDesktopSink();
        using var settings = new NotificationSettingsBridgeDispatcher(f.Root, () => f.Host.Generation, () => true, desktop: desktop);
        using var runtime = new StarBridge.HostRuntime.AccountBridgeRuntime(f.Host);
        File.WriteAllText(Path.Combine(f.Root, "notification-settings.v1.json"),
            JsonSerializer.Serialize(new LocalNotificationSettings(WindowsEnabled: true, TradeWindowsEnabled: true), BridgeProtocol.JsonOptions));
        runtime.ConfigureTradeNotifications(settings);
        var cards = new List<TradeNotificationEvent>();
        f.Host.MarketplaceNoticePushed += (_, _, notice) => cards.Add(notice);
        await f.Read();
        Check(cards.Count == 0 && desktop.Notices.Count == 0, "The first inbox read only sets the baseline; existing unread trade messages never pop");
        f.Scm.Extra.Add((21, 1));
        var inbox = await f.Read();
        Check(inbox.GetProperty("items").EnumerateArray().Count(x => x.GetProperty("category").ValueEquals("trade")) == 2,
            "The inbox poll returns the new trade beside the baseline trade");
        Check(cards.Count == 1 && cards[0].Key == TradeNotificationEvent.KeyFor("station", 21) &&
            cards[0].SubType == 4 && !cards[0].Chat && desktop.Notices.Count == 1,
            "Reading the new inbox trade through the host poll submits one Windows notification");
        Check(desktop.Notices[0].Trade == new TradeNotificationContent("对方已发货", "Aurora", "shipped", "Aurora", 2),
            "Windows poll preserves the exact localized card fields");
        Check(inbox.GetProperty("items").EnumerateArray().Any(x =>
            x.GetProperty("title").ValueEquals("订单已发货") && x.GetProperty("body").ValueEquals("对方已发货，打开交易单确认收货。")),
            "The same poll shows fixed copy in the notification inbox");
        await f.Read(); await f.Read();
        Check(cards.Count == 1 && desktop.Notices.Count == 1, "The same message never submits a second Windows notification on later polls");
        f.Scm.Marked.Add(22); f.Scm.Extra.Add((22, 1));
        f.Scm.Extra.Add((23, 2)); f.Scm.Extra.Add((24, 0));
        await f.Read();
        Check(cards.Count == 1, "Already-read trade messages, trade-chat fallbacks and system messages never pop");
        // A trading-hall page read sees a new message first; the poll still raises its card once.
        f.Scm.Extra.Add((25, 1));
        var session = f.HostFixtureSession;
        await f.OAuth.MarketplaceNoticesAsync(session, BridgePayload.From(new { schemaVersion = 1, operation = "page", page = 1 }),
            () => true, default);
        Check(cards.Count == 1, "Trading-hall page reads never raise cards themselves");
        await f.Read();
        Check(cards.Count == 2 && cards[1].Key == StarBridge.HostRuntime.Notifications.TradeNotificationEvent.KeyFor("station", 25),
            "Hall reads do not suppress the poll's first sighting");
        // Several new messages in one poll arrive oldest first.
        f.Scm.Extra.Add((26, 1)); f.Scm.Extra.Add((27, 1));
        await f.Read();
        Check(cards.Count == 4 && cards[2].Key == StarBridge.HostRuntime.Notifications.TradeNotificationEvent.KeyFor("station", 26) &&
            cards[3].Key == StarBridge.HostRuntime.Notifications.TradeNotificationEvent.KeyFor("station", 27), "Batch is delivered oldest first");
        Console.WriteLine("PASS hotfix 10-29 inbox poll raises trade cards: baseline, once per message, unread trade only, hall reads isolated");
        await PollFallbackRaces();
    }

    private sealed class PollDesktopSink : IDesktopNotificationSink
    {
        internal readonly List<DesktopNotification> Notices = [];
        public ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose() { }
    }

    // CX-T34: a first poll racing a pending "read all" that then fails, and a stale read after re-login.
    private static async Task PollFallbackRaces()
    {
        using (var f = new Fixture())
        {
            var cards = new List<StarBridge.HostRuntime.Notifications.TradeNotificationEvent>();
            f.Host.MarketplaceNoticePushed += (_, _, notice) => cards.Add(notice);
            var owner = OAuthPkceClient.ChatOwner(f.HostFixtureSession);
            var gate = new object();
            var capture = typeof(OAuthPkceClient).GetMethod("CaptureStationRead", BindingFlags.NonPublic | BindingFlags.Instance)!;
            var finish = typeof(OAuthPkceClient).GetMethod("FinishStationRead", BindingFlags.NonPublic | BindingFlags.Instance)!;
            // "Read all" in flight during the very first poll, then it fails (no confirm, just finish).
            var pending = capture.Invoke(f.OAuth, [owner, (Func<bool>)(() => true), gate, null, true])!;
            await f.Read();
            finish.Invoke(f.OAuth, [pending]);
            await f.Read(); await f.Read();
            Check(cards.Count == 0, "Rows skipped during a pending read-all never pop later when that read-all fails");
            f.Scm.Extra.Add((31, 1));
            await f.Read();
            Check(cards.Count == 1, "A genuinely new message after the race still pops once");
        }
        using (var f = new Fixture())
        {
            var cards = new List<StarBridge.HostRuntime.Notifications.TradeNotificationEvent>();
            f.Host.MarketplaceNoticePushed += (_, _, notice) => cards.Add(notice);
            var handler = typeof(ScmAccountBridgeHost).GetMethod("OnStationTradeDiscovered", BindingFlags.NonPublic | BindingFlags.Instance)!;
            await f.Read();
            f.Scm.Extra.Add((32, 1));
            // Capture the poll's event and replay it as if it arrived after the read went stale.
            var seen = new List<(string Owner, StarBridge.HostRuntime.Notifications.TradeNotificationEvent Notice, Func<bool> Current)>();
            void Spy(string o, StarBridge.HostRuntime.Notifications.TradeNotificationEvent n, Func<bool> current) => seen.Add((o, n, current));
            f.OAuth.StationTradeDiscovered += Spy;
            await f.Read();
            f.OAuth.StationTradeDiscovered -= Spy;
            Check(seen.Count == 1 && cards.Count == 1 && seen[0].Current(), "The live read still pops normally; its real predicate holds");
            // 1. Receipt epoch moves on (account cleared / re-login): the real predicate turns false.
            f.OAuth.ClearNotificationTradeReferences();
            Check(!seen[0].Current(), "Clearing receipts invalidates the read's own predicate");
            handler.Invoke(f.Host, [seen[0].Owner, seen[0].Notice, seen[0].Current]);
            Check(cards.Count == 1, "An event from a read before the epoch change never publishes");
        }
        using (var f = new Fixture())
        {
            var cards = new List<StarBridge.HostRuntime.Notifications.TradeNotificationEvent>();
            f.Host.MarketplaceNoticePushed += (_, _, notice) => cards.Add(notice);
            var handler = typeof(ScmAccountBridgeHost).GetMethod("OnStationTradeDiscovered", BindingFlags.NonPublic | BindingFlags.Instance)!;
            await f.Read();
            f.Scm.Extra.Add((33, 1));
            var seen = new List<(string Owner, StarBridge.HostRuntime.Notifications.TradeNotificationEvent Notice, Func<bool> Current)>();
            void Spy(string o, StarBridge.HostRuntime.Notifications.TradeNotificationEvent n, Func<bool> current) => seen.Add((o, n, current));
            f.OAuth.StationTradeDiscovered += Spy;
            await f.Read();
            f.OAuth.StationTradeDiscovered -= Spy;
            // 2. Same account, new Host generation (sign-out and back in): the read's context check fails.
            var generation = typeof(ScmAccountBridgeHost).GetField("_generation", BindingFlags.NonPublic | BindingFlags.Instance)!;
            generation.SetValue(f.Host, (long)generation.GetValue(f.Host)! + 1);
            Check(!seen[0].Current(), "A newer Host generation invalidates the read's own predicate");
            handler.Invoke(f.Host, [seen[0].Owner, seen[0].Notice, seen[0].Current]);
            Check(cards.Count == 1, "An event from the previous generation is never re-stamped with the current generation");
        }
        Console.WriteLine("PASS hotfix 10-29 poll races: pending read-all never seeds old cards; stale reads never publish");
    }

    private static string Reference(JsonElement row) => row.GetProperty("reference").GetString()!;
    private sealed class Fixture : IDisposable
    {
        internal readonly ScmHandler Scm = new();
        internal readonly RelayHandler Relay = new();
        internal readonly ScmAccountBridgeHost Host;
        private readonly AccountSafetyClient _safety;
        internal readonly OAuthPkceClient OAuth;
        internal readonly ScmOAuthSession HostFixtureSession;
        // A throwaway profile cache, never inside the repository or a real data root.
        private readonly string _root = Directory.CreateTempSubdirectory("starbridge-inbox-scm-").FullName;
        internal string Root => _root;
        internal Fixture(string[]? scopes = null, string subject = "fixture-owner")
        {
            var uri = new Uri("https://fixture.invalid/");
            OAuth = new OAuthPkceClient(new ScmHttpClient(Scm), new Vault(), new("fixture", uri, uri, uri, "desktop", "api", "", "/callback"));
            HostFixtureSession = new("fixture", subject, "Fixture", "synthetic", DateTimeOffset.UtcNow.AddHours(1), scopes ?? ["profile.read", "profile.write"]);
            _safety = new AccountSafetyClient(uri, Relay);
            Host = new(OAuth, new ScmProfileCacheStore(_root), "fixture", () => null,
                HostFixtureSession, 1, accountSafety: _safety);
        }
        internal Task<JsonElement> Read(bool allowScmCache = false) =>
            ReadPayload(new { schemaVersion = 1, allowScmCache });
        internal async Task<JsonElement> ReadPayload(object payload) =>
            BridgePayload.From(await Host.ReadNotificationInboxAsync(Host.CurrentContext!, BridgePayload.From(payload), default));
        internal async Task<JsonElement> Mark(JsonElement[] rows) => BridgePayload.From(await Host.MarkNotificationInboxReadAsync(Host.CurrentContext!, BridgePayload.From(new { schemaVersion = 1, references = rows.Select(Reference).ToArray() }), default));
        public void Dispose()
        {
            Host.Dispose(); _safety.Dispose(); Scm.Dispose();
            try { Directory.Delete(_root, true); } catch (IOException) { }
        }
    }
    private static HttpResponseMessage Response(object data) => new(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(data, new JsonSerializerOptions(JsonSerializerDefaults.Web))) };
    private sealed class RelayHandler : HttpMessageHandler
    {
        internal readonly List<string> Marked = [];
        internal int Writes, Reads;
        internal NotificationItemContract[]? CustomRows;
        internal bool ShortReceipt;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.Method == HttpMethod.Post)
            {
                Check(request.RequestUri!.AbsolutePath == "/api/notifications/read", "relay mark route");
                Writes++;
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var ids = doc.RootElement.GetProperty("notificationIds").EnumerateArray().Select(x => x.GetString()!);
                Marked.AddRange(ShortReceipt ? ids.Take(1) : ids);
                return Response(new NotificationReadResponseContract(Marked.Count, DateTimeOffset.UtcNow));
            }
            Check(request.RequestUri!.AbsolutePath == "/api/notifications", "relay read route");
            Reads++;
            var time = DateTimeOffset.FromUnixTimeMilliseconds(1760000000002);
            if (CustomRows is { } rows)
            {
                if (ShortReceipt) rows = rows.Select(row => Marked.Contains(row.NotificationId)
                    ? row with { ReadAt = time } : row).ToArray();
                return Response(new NotificationInboxContract(rows, rows.Length, 0, time));
            }
            return Response(new NotificationInboxContract([
                new("relay-one", "system", "normal", "Relay", "Body", time, null, "", "", null, "system", "test"),
                new("relay-chat", "social", "normal", "Chat", "Body", time, null, "", "friend_chat", null, "system", "test")
            ], 2, 0, time));
        }
    }
    private sealed class ScmHandler : HttpMessageHandler
    {
        internal int Reads, Writes, Subtype = 4, HistoryCount;
        internal string? Failure, LastQuery;
        internal bool Many, SensitiveText, InsertAfterSecondPage;
        private bool _inserted;
        internal object[]? CustomRows;
        internal readonly List<long> Marked = [];
        // Newer rows placed on top of page one (id, type); later entries are newer.
        internal readonly List<(int Id, int Type)> Extra = [];
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var write = request.Method == HttpMethod.Put;
            Check(request.RequestUri!.AbsolutePath == (write ? "/app-api/member/message/mark-read" : "/app-api/member/message/page"), "SCM route");
            if (write) Writes++; else { Reads++; LastQuery = request.RequestUri.Query; }
            if (Failure == "timeout") throw new TaskCanceledException("fixture timeout");
            if (int.TryParse(Failure, out var status)) return new((HttpStatusCode)status) { Content = new StringContent("{}") };
            if (Failure == "malformed") return Response(new { code = 0, data = "invalid" });
            if (write)
            {
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                Marked.Add(doc.RootElement.GetProperty("id").GetInt64());
                return Response(new { code = 0, data = Failure != "false" });
            }
            object Message(int id, int type, object time, bool read = false) => new {
                id, type, subType = type == 0 ? 0 : Subtype, title = id == 21 ? "订单已发货" : type == 1 ? new string('T', 2100) : "Fixture",
                content = id == 21 ? "卖家 Pilot 已发货Aurora，数量：2，联系方式：pilot@example.invalid，请注意查收并确认收货。" :
                    SensitiveText ? "TXN-private-123 987654321 876543219" : type == 1 ? new string('B', 20100) : "Body",
                isRead = read || Marked.Contains(id) ? 1 : 0, createTime = time,
                userId = 987654321, senderId = 876543219,
                orderInfo = type == 0 ? null : new { transactionId = "TXN-private-123", traderId = 876543219, productUrl = "https://fixture.invalid/private-product" }
            };
            var query = System.Web.HttpUtility.ParseQueryString(request.RequestUri.Query);
            var page = int.Parse(query["pageNo"]!, CultureInfo.InvariantCulture);
            if (HistoryCount > 0)
            {
                var offset = (page - 1) * 50;
                var batch = Enumerable.Range(offset + 1, Math.Clamp(HistoryCount - offset, 0, 50))
                    .Select(id => Message(id, 0, 1760000000000L)).ToArray();
                return Response(new { code = 0, data = new { list = batch, total = HistoryCount } });
            }
            var list = CustomRows ?? (Many ? Enumerable.Range(_inserted ? 0 : 1, _inserted ? 61 : 60)
                .Select(id => Message(id == 0 ? 1000 : id, 0, 1760000000000L)).ToArray() :
                Extra.AsEnumerable().Reverse().Select(e => Message(e.Id, e.Type, 1760000001000L + e.Id))
                    .Concat(new[] { Message(11, 1, 1760000000004L), Message(12, 2, 1760000000003L), Message(13, 0, "2025-10-09T08:53:20Z", true), Message(14, 0, "2025-10-09 08:53:19") })
                    .ToArray());
            // BUILD128: the fixture now honors the requested page while keeping the full total.
            if (page == 2 && InsertAfterSecondPage) _inserted = true;
            return Response(new { code = 0, data = new { list = list.Skip((page - 1) * 50).Take(50).ToArray(), total = list.Length } });
        }
    }
    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string value) => throw new Exception("fixture must not persist credentials");
        public void DeleteRefreshToken(string key) => throw new Exception("fixture must not delete credentials");
    }
}
