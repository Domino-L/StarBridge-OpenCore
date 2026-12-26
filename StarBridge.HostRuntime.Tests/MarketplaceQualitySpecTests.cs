using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.NativeBridge;

// SCM deacab43d (2026-12-25) replaced the quality text "qualityData" with the object "qualitySpec", and
// "qualityInfo" with "qualityProfile". Both servers must read the same in the client, and a write must
// carry exactly the field the running server knows. In-memory SCM only.
internal static class MarketplaceQualitySpecTests
{
    private const string ExactText = """{"type":"material","quality":702}""";
    private const string MinimumText = """{"type":"material","qualityMin":975}""";
    private const string BlueprintText = """{"type":"blueprint","bonuses":[{"property":"Damage","value":0.12}]}""";
    private const string Exact = """{"kind":"MATERIAL","mode":"EXACT","quality":702,"qualityMin":null,"selfReported":true,"bonuses":null}""";
    private const string Minimum = """{"kind":"MATERIAL","mode":"MIN","qualityMin":975}""";
    private const string Blueprint = """{"kind":"BLUEPRINT_PRODUCT","mode":"EXACT","bonuses":[{"key":"Damage","value":1.12}]}""";

    internal static async Task Run()
    {
        var failed = new List<string>();
        var passed = 0;
        async Task Case(string name, Func<Task> body)
        {
            try { await body(); passed++; }
            catch (Exception e) { failed.Add(name); Console.WriteLine($"FAIL quality spec / {name}: {e.GetType().Name}: {e.Message}"); }
        }
        Task Sync(Action body) { body(); return Task.CompletedTask; }
        await Case("own listings and checklists", () => Sync(OwnListings));
        await Case("hall quotes", () => Sync(HallQuotes));
        await Case("trades", () => Sync(Trades));
        await Case("chat card", () => Sync(ChatCard));
        await Case("warehouse", () => Sync(Warehouse));
        await Case("bundle price rule", () => Sync(BundlePrice));
        await Case("unreadable specs", () => Sync(Unreadable));
        await Case("compatibility period", () => Sync(BothFields));
        await Case("quality tiers", QualityTiers);
        await Case("item quality rule", () => Sync(QualityRule));
        await Case("tradable search", TradableSearch);
        await Case("refusals are explained", () => Sync(Refusals));
        await Case("quality zero is a quality", QualityZero);
        await Case("no quality: neither field, no extra read", NoQuality);
        await Case("create with quality", CreateWithQuality);
        await Case("create from checklist", CreateFromChecklist);
        await Case("update", Update);
        await Case("checklist write", ChecklistWrite);
        await Case("checklist edit keeps stored qualities", ChecklistKeeps);
        await Case("both fields at once is the new server", BothFieldsWrite);
        await Case("unknown server is never written", UnknownServer);
        Console.WriteLine($"Marketplace quality spec: passed={passed}, failed={failed.Count}");
        if (failed.Count != 0) throw new Exception("Marketplace quality spec failed: " + string.Join(", ", failed));
        Console.WriteLine("PASS marketplace quality: old and new SCM shapes");
        if (Environment.GetEnvironmentVariable("STARBRIDGE_QUALITY_PREVIEW_OUT") is { Length: > 0 } folder) await WritePreviews(folder);
    }

    // ---- reads ----

    private static readonly (string Name, string Fields, string? Expected)[] Shapes =
    [
        ("old exact", Old(ExactText), ExactText), ("old minimum", Old(MinimumText), MinimumText),
        ("old blueprint", Old(BlueprintText), BlueprintText), ("old null", "\"qualityData\":null", null), ("old absent", "\"x\":1", null),
        ("new exact", New(Exact), ExactText), ("new minimum", New(Minimum), MinimumText),
        ("new blueprint", New(Blueprint), BlueprintText), ("new null", New("null"), null),
        ("new unset", New("""{"mode":"UNSET"}"""), null),
    ];

    private static void OwnListings()
    {
        foreach (var (name, fields, expected) in Shapes)
        {
            var row = Json("{\"id\":5,\"orderNumber\":\"O1\",\"displayType\":1,\"creatorType\":1,\"itemDetails\":[{\"itemId\":17," + fields + "}]}");
            Same(BridgePayload.From(MarketplaceListingProjection.Order(row)), expected, "own listing " + name);
            Same(BridgePayload.From(MarketplaceListingProjection.Manifest(row)).GetProperty("items")[0], expected, "checklist line " + name);
        }
    }

    private static void HallQuotes()
    {
        foreach (var (name, fields, expected) in Shapes)
        {
            var quote = BridgePayload.From(ScmMarketplaceReader.Quote(Json(
                "{\"orderNumber\":\"O1\",\"itemDetails\":[{\"itemId\":17," + fields + "}],\"wantedItems\":[{\"itemId\":18," + fields + "}]}"), null));
            Same(quote.GetProperty("items")[0], expected, "quote " + name);
            Same(quote.GetProperty("wantedItems")[0], expected, "wanted " + name);
        }
        bool HasInfo(string fields) => BridgePayload.From(ScmMarketplaceReader.Quote(Json(
            "{\"itemDetails\":[{\"itemId\":17," + fields + "}]}"), null)).GetProperty("items")[0]
            .TryGetProperty("qualityInfo", out var info) && info.ValueKind == JsonValueKind.String;
        Check(HasInfo("""  "qualityInfo":"{\"type\":\"material\"}" """), "old item info kept");
        Check(HasInfo(Profile("MATERIAL", "OPTIONAL_EXACT")), "a tradable material states its quality");
        Check(!HasInfo(Profile("MATERIAL", "DISABLED")), "SCM refuses any quality for this material");
        Check(!HasInfo(Profile("BLUEPRINT_PRODUCT", "OPTIONAL_EXACT")), "SCM refuses a 0-1000 quality for a crafted item");
        Check(!HasInfo("\"qualityProfile\":null"), "no profile, no quality");
    }

    private static void Trades()
    {
        foreach (var (name, fields, expected) in Shapes)
        {
            var project = BridgePayload.From(MarketplaceTradePolicy.Project(Json(
                "{\"displayType\":1," + fields + ",\"itemDetails\":[{\"itemId\":17," + fields + "}],\"wantedItems\":[{\"itemId\":18," + fields + "}]}")));
            Same(project, expected, "trade " + name);
            Same(project.GetProperty("itemDetails")[0], expected, "trade item " + name);
            Same(project.GetProperty("wantedItems")[0], expected, "trade wanted item " + name);
            Same(BridgePayload.From(MarketplaceTradePolicy.Project(Json("{\"displayType\":1," + fields + "}"))), expected, "trade list row " + name);
            Same(BridgePayload.From(MarketplaceTradePolicy.Project(Json("{\"displayType\":1,\"itemDetails\":[{\"itemId\":17," + fields + "}]}"))),
                expected, "trade quality lifted from its item " + name);
        }
    }

    private static void ChatCard()
    {
        foreach (var (name, fields, expected) in Shapes)
        {
            var message = JsonSerializer.SerializeToElement(new { id = 1, fromUserId = 2, quoteType = "order",
                quoteSnapshot = "{\"orderNo\":\"SO88\"," + fields + "}" });
            Same(BridgePayload.From(MarketplaceChat.Message(message, 2)).GetProperty("quote"), expected, "chat card " + name);
        }
    }

    private static void Warehouse()
    {
        foreach (var (name, fields, expected) in Shapes)
        {
            Same(BridgePayload.From(MarketplaceWarehouse.Inventory(Json("{\"id\":9," + fields + "}"))), expected, "stock " + name);
            Same(BridgePayload.From(MarketplaceWarehouse.Ledger(Json("{\"id\":9," + fields + "}"))), expected, "ledger " + name);
        }
    }

    // The same SCM change made a bundle's price multiply by quantity, so the client's warning must know the server.
    private static void BundlePrice()
    {
        foreach (var (fields, expected) in new (string, bool?)[] { (Old(ExactText), false), (New("null"), true), (Old(ExactText) + "," + New(Exact), true) })
        {
            var row = Json("{\"itemDetails\":[{\"itemId\":17," + fields + "}]}");
            Check(BridgePayload.From(ScmMarketplaceReader.Quote(row, null)).GetProperty("bundlePriceMultiplied").GetBoolean() == expected, "quote " + fields);
            Check(BridgePayload.From(MarketplaceListingProjection.Manifest(row)).GetProperty("bundlePriceMultiplied").GetBoolean() == expected, "checklist " + fields);
        }
        var empty = BridgePayload.From(ScmMarketplaceReader.Quote(Json("{\"itemDetails\":[]}"), null));
        Check(!empty.TryGetProperty("bundlePriceMultiplied", out _), "no item row, no claim");
    }

    // A shape we do not know shows no quality; it never breaks the page or invents a number.
    private static void Unreadable()
    {
        foreach (var spec in new[] { "7", "\"text\"", "[]", "{}", """{"kind":"OTHER","mode":"EXACT","quality":5}""",
            """{"kind":"MATERIAL","mode":"LATER","quality":5}""", """{"kind":"MATERIAL","mode":"EXACT","quality":1001}""",
            """{"kind":"MATERIAL","mode":"EXACT","quality":"5"}""", """{"kind":"MATERIAL","mode":"MIN","quality":5}""",
            """{"kind":"BLUEPRINT_PRODUCT","mode":"EXACT"}""", """{"kind":"BLUEPRINT_PRODUCT","mode":"EXACT","bonuses":[]}""",
            """{"kind":"BLUEPRINT_PRODUCT","mode":"EXACT","bonuses":[{"key":7,"value":1.1}]}""" })
        {
            Same(BridgePayload.From(ScmMarketplaceReader.Quote(Json("{\"itemDetails\":[{\"itemId\":17," + New(spec) + "}]}"), null)).GetProperty("items")[0], null, "quote " + spec);
            Same(BridgePayload.From(MarketplaceWarehouse.Inventory(Json("{" + New(spec) + "}"))), null, "stock " + spec);
        }
    }

    // If SCM answers with both fields for a while, a filled one wins over an empty one.
    private static void BothFields()
    {
        JsonElement Read(string fields) => BridgePayload.From(MarketplaceWarehouse.Inventory(Json("{" + fields + "}")));
        Same(Read(Old(MinimumText) + "," + New(Exact)), ExactText, "new field first");
        Same(Read(Old(MinimumText) + "," + New("null")), MinimumText, "old field when the new one is empty");
    }

    private static async Task QualityTiers()
    {
        foreach (var modern in new[] { false, true })
        {
            using var reader = new ScmMarketplaceReader(new("https://catalog.invalid/"), new Catalog(modern));
            var tiers = BridgePayload.From(await reader.ReadAsync("qualityTiers", 0, "17", 0, 0, 1, default));
            Check(tiers.GetRawText().Contains("702"), (modern ? "new" : "old") + " SCM quality reaches the tiers: " + tiers.GetRawText());
        }
    }

    // What the publish dialog may offer comes only from SCM's own profile, never from a list in the client.
    private static void QualityRule()
    {
        string Material(string acquisition, string trade) =>
            "\"qualityProfile\":{\"kind\":\"MATERIAL\",\"acquisition\":{" + acquisition + "},\"trade\":{" + trade + "}}";
        const string optional = "\"inputMode\":\"OPTIONAL_MANUAL\",\"allowUnset\":true";
        const string select = "\"inputMode\":\"QUANTIZED_SELECT\",\"allowUnset\":true";
        const string bands = "\"mode\":\"QUANTIZED\",\"minQuality\":0,\"maxQuality\":1000,\"bands\":[{\"mappedValue\":588},{\"mappedValue\":0},{\"mappedValue\":346},{\"mappedValue\":588},{\"mappedValue\":null},{\"mappedValue\":1001}]";
        foreach (var (fields, expected) in new (string, string?)[]
        {
            (Material(bands, select), """{"min":0,"max":1000,"required":false,"values":[0,346,588]}"""),
            (Material(bands, optional), """{"min":0,"max":1000,"required":false,"values":[0,346,588]}"""),
            (Material("\"mode\":\"CONTINUOUS\",\"minQuality\":200,\"maxQuality\":800,\"bands\":[]", optional), """{"min":200,"max":800,"required":false}"""),
            (Material("\"mode\":\"FIXED\",\"referenceQuality\":500", optional), """{"min":0,"max":1000,"required":false,"fixed":500}"""),
            (Material("\"mode\":\"UNKNOWN\",\"referenceQuality\":500", optional), """{"min":0,"max":1000,"required":false}"""),
            (Material("\"mode\":\"CONTINUOUS\"", "\"inputMode\":\"REQUIRED_EXACT\",\"allowUnset\":false"), """{"min":0,"max":1000,"required":true}"""),
            // Nothing SCM would accept: no box at all.
            (Material("\"mode\":\"QUANTIZED\",\"bands\":[]", select), null),
            (Material("\"mode\":\"NOT_APPLICABLE\"", optional), null),
            (Material("\"mode\":\"UNKNOWN\"", "\"inputMode\":\"DISABLED\""), null),
            ("\"qualityProfile\":{\"kind\":\"MATERIAL\"}", null),
            (Profile("BLUEPRINT_PRODUCT", "OPTIONAL_MANUAL"), null), ("\"qualityProfile\":null", null),
        })
        {
            var order = Json("{\"orderNumber\":\"O1\",\"displayType\":1,\"creatorType\":1,\"itemDetails\":[{\"itemId\":17," + fields + "}]}");
            var own = BridgePayload.From(MarketplaceListingProjection.Order(order));
            var item = BridgePayload.From(ScmMarketplaceReader.Quote(order, null)).GetProperty("items")[0];
            foreach (var row in new[] { own, item })
                Check(row.TryGetProperty("qualityRule", out var rule) == expected is not null &&
                    (expected is null || JsonNode.DeepEquals(JsonNode.Parse(rule.GetRawText()), JsonNode.Parse(expected))), fields + ": " + row.GetRawText());
            Check(own.GetProperty("hasQuality").GetBoolean() == expected is not null, "a copy knows whether a quality fits: " + fields);
        }
        var old = BridgePayload.From(MarketplaceListingProjection.Order(Json("{\"itemDetails\":[{\"itemId\":17,\"qualityInfo\":\"{}\"}]}")));
        Check(!old.TryGetProperty("qualityRule", out _) && !old.TryGetProperty("hasQuality", out _), "the old SCM states no rule");
    }

    private static async Task TradableSearch()
    {
        var catalog = new Search();
        using var reader = new ScmMarketplaceReader(new("https://catalog.invalid/"), catalog);
        MarketplacePublicRead? Parse(string options) => MarketplacePublicRead.Parse(Json(
            "{\"schemaVersion\":1,\"operation\":\"search\",\"keyword\":\"gold\",\"options\":" + options + "}"));
        var read = Parse("""{"scope":"TRADABLE"}""") ?? throw new InvalidOperationException("the tradable search is refused");
        var found = BridgePayload.From(await read.ExecuteAsync(reader, default)).GetProperty("data").GetProperty("rows");
        Check(catalog.Last!.EndsWith("&scope=TRADABLE", StringComparison.Ordinal), "picking an item asks for tradable ones: " + catalog.Last);
        Check(found[0].GetProperty("qualityRule").GetProperty("values").GetArrayLength() == 1, "the picked item states its grades");
        Check(!found[1].GetProperty("tradable").GetBoolean(), "an item SCM does not trade says so");
        await reader.ReadAsync("search", 0, "gold", 0, 0, 1, default);
        Check(!catalog.Last!.Contains("scope", StringComparison.Ordinal), "looking things up is not narrowed");
        foreach (var bad in new[] { """{"scope":"WIKI"}""", """{"scope":7}""", """{"scope":"TRADABLE","minQuality":"1"}""", "{}", "[]" })
            Check(Parse(bad) is null, "only the one known option passes: " + bad);
    }

    private static void Refusals()
    {
        foreach (var (code, message, expected) in new (int, string?, string)[]
        {
            (1011009004, "材料品质须选择有效档位，物品 ID 59077", "listing_quality_invalid"),
            (1011009004, "该物品必须标注品质，物品 ID 1", "listing_quality_invalid"),
            (1011009004, "蓝图属性超出允许区间，物品 ID 1", "listing_quality_invalid"),
            (1011009004, "SC-订单主数据不合法，请检查数据", "trade_rejected"), (1011009004, null, "trade_rejected"),
            (1011012007, "清单中包含无效的物品ID：59971", "listing_not_tradable"),
            (1011010014, null, "listing_quality_warehouse"), (1011010018, null, "listing_quality_locked"),
        })
            Check(OAuthPkceClient.TradeRejection(BridgePayload.From(new { code, msg = message })) == "marketplace." + expected, code + " " + message);
    }

    // 0 is a grade a member can state; only a missing value means none.
    private static async Task QualityZero()
    {
        const string text = """{"type":"material","quality":0}""", minimum = """{"type":"material","qualityMin":0}""";
        const string spec = """{"kind":"MATERIAL","mode":"EXACT","quality":0,"selfReported":true}""", least = """{"kind":"MATERIAL","mode":"MIN","qualityMin":0}""";
        foreach (var (fields, expected) in new[] { (New(spec), text), (New(least), minimum), (Old(text), text), (Old(minimum), minimum) })
        {
            Same(BridgePayload.From(MarketplaceWarehouse.Inventory(Json("{" + fields + "}"))), expected, "stock " + fields);
            Same(BridgePayload.From(MarketplaceListingProjection.Order(Json("{\"itemDetails\":[{" + fields + "}]}"))), expected, "own listing " + fields);
        }
        foreach (var modern in new[] { false, true })
        foreach (var side in new[] { "sell", "buy" })
        {
            var scm = new Scm(modern);
            await Write(scm, WithQuality.Replace("702", "0").Replace("sell", side));
            Item(scm, modern ? null : side == "buy" ? minimum : text, modern ? side == "buy" ? least : spec : null);
        }
    }

    // ---- writes ----

    private static async Task NoQuality()
    {
        foreach (var modern in new[] { false, true })
        {
            var scm = new Scm(modern);
            await Write(scm, """{"operation":"create","itemId":17,"side":"sell","quantity":2,"price":12.5,"expiryDays":7,"visible":true,"location":"31"}""");
            Check(scm.Reads.Count == 0, "a listing without quality needs no extra read");
            Item(scm, null, null);
            foreach (var blank in new[] { "null", "\"\"" })
            {
                scm = new Scm(modern);
                await Write(scm, """{"operation":"create","itemId":17,"side":"buy","quantity":2,"price":12.5,"expiryDays":7,"visible":true,"location":"31","quality":""" + blank + "}");
                Item(scm, null, null);
            }
            scm = new Scm(modern);
            await Write(scm, """{"operation":"listCreate","name":"Kit","items":[{"itemId":17,"quantity":2,"price":3},{"itemId":18,"quantity":1,"price":4}]}""");
            Check(scm.Reads.Count == 0, "a checklist without quality needs no extra read");
            Item(scm, null, null);
            scm = new Scm(modern) { Quality = Exact, OldQuality = ExactText };
            await Write(scm, """{"operation":"update","id":"O1","quantity":3,"price":14.5,"expiryDays":14,"visible":false}""");
            Field(scm.Body!, null, null, "a price edit leaves the stored quality alone");
        }
    }

    private static async Task CreateWithQuality()
    {
        foreach (var (side, spec, text) in new[] {
            ("sell", """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""", ExactText),
            ("buy", """{"kind":"MATERIAL","mode":"MIN","qualityMin":702}""", """{"type":"material","qualityMin":702}""") })
        foreach (var modern in new[] { false, true })
        {
            var scm = new Scm(modern);
            await Write(scm, "{\"operation\":\"create\",\"itemId\":17,\"side\":\"" + side + "\",\"quantity\":2,\"price\":12.5,\"expiryDays\":7,\"visible\":true,\"location\":\"31\",\"quality\":702}");
            Item(scm, modern ? null : text, modern ? spec : null);
            Check(scm.Reads.Count == 1, "one read tells the servers apart");
        }
        // The first rows may lack item facts on the old server; a later row still answers.
        var sparse = new Scm(true) { EmptyFirst = true };
        await Write(sparse, WithQuality);
        Item(sparse, null, """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""");
        // Bad input is refused before anything is sent.
        var untouched = new Scm(true);
        await Refused(untouched, WithQuality.Replace("702", "1001"), "marketplace.listing_invalid");
        Check(untouched.Reads.Count == 0, "bad quality is refused before the read");
    }

    private static async Task CreateFromChecklist()
    {
        const string listing = """{"operation":"create","manifestId":5,"side":"SIDE","quantity":1,"price":9,"expiryDays":7,"visible":true,"location":"31"}""";
        string For(string side) => listing.Replace("SIDE", side);
        var scm = new Scm(false) { OldQuality = ExactText };
        await Write(scm, For("sell"));
        Item(scm, ExactText, null);
        scm = new Scm(true) { Quality = Exact };
        await Write(scm, For("sell"));
        Item(scm, null, """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""");
        Check(scm.Reads.Count == 1, "the checklist read already names the server");
        scm = new Scm(true) { Quality = Blueprint };
        await Write(scm, For("sell"));
        Item(scm, null, Blueprint);
        // A buy order states a minimum; SCM refuses an exact value there.
        scm = new Scm(true) { Quality = Exact };
        await Write(scm, For("buy"));
        Item(scm, null, """{"kind":"MATERIAL","mode":"MIN","qualityMin":702}""");
        foreach (var unset in new[] { "null", """{"mode":"UNSET"}""" })
        {
            scm = new Scm(true) { Quality = unset };
            await Write(scm, For("sell"));
            Item(scm, null, null);
        }
        // An unknown quality on a checklist line must not be dropped in silence.
        scm = new Scm(true) { Quality = """{"kind":"OTHER","mode":"EXACT","quality":5}""" };
        await Refused(scm, For("sell"), "marketplace.listing_invalid");
    }

    private static async Task Update()
    {
        const string edit = """{"operation":"update","id":"O1","quantity":3,"price":14.5,"expiryDays":14,"visible":false,"quality":702}""";
        foreach (var creator in new[] { 0, 1 })
        {
            var spec = creator == 0 ? """{"kind":"MATERIAL","mode":"MIN","qualityMin":702}""" : """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""";
            var text = creator == 0 ? """{"type":"material","qualityMin":702}""" : ExactText;
            foreach (var modern in new[] { false, true })
            {
                var scm = new Scm(modern) { Creator = creator };
                await Write(scm, edit);
                Field(scm.Body!, modern ? null : text, modern ? spec : null, "changed quality");
                Check(scm.Reads.Count == 1, "the order read already names the server");
                // SCM compares the whole spec: a value stored without selfReported must not be sent back with it.
                scm = new Scm(modern) { Creator = creator, OldQuality = text,
                    Quality = spec.Replace(",\"selfReported\":true", "") };
                await Write(scm, edit);
                Field(scm.Body!, null, null, "the same quality is not sent again");
            }
        }
    }

    private static async Task ChecklistWrite()
    {
        foreach (var op in new[] { "listCreate", "listUpdate" })
        foreach (var modern in new[] { false, true })
        {
            var scm = new Scm(modern);
            await Write(scm, "{\"operation\":\"" + op + "\",\"id\":5,\"name\":\"Kit\",\"items\":[{\"itemId\":17,\"quantity\":2,\"price\":3,\"quality\":702},{\"itemId\":18,\"quantity\":1,\"price\":4}]}");
            Item(scm, modern ? null : ExactText, modern ? """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""" : null);
            Field(scm.Body!["items"]![1]!, null, null, "the line without quality");
        }
    }

    // SCM replaces the whole checklist: a line sent without its stored quality would lose it.
    private static async Task ChecklistKeeps()
    {
        const string edit = """{"operation":"listUpdate","id":5,"name":"Kit","items":[{"itemId":17,"quantity":2,"price":3},{"itemId":18,"quantity":1,"price":4,"quality":640},{"itemId":19,"quantity":1,"price":4}]}""";
        foreach (var stored in new[] { (Spec: Exact, Text: ExactText, Kept: """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}"""),
            (Spec: Minimum, Text: MinimumText, Kept: Minimum), (Spec: Blueprint, Text: BlueprintText, Kept: Blueprint) })
        foreach (var modern in new[] { false, true })
        {
            var scm = new Scm(modern) { Quality = stored.Spec, OldQuality = stored.Text };
            await Write(scm, edit);
            Item(scm, modern ? null : stored.Text, modern ? stored.Kept : null);
            Field(scm.Body!["items"]![1]!, modern ? null : """{"type":"material","quality":640}""",
                modern ? """{"kind":"MATERIAL","mode":"EXACT","quality":640,"selfReported":true}""" : null, "the line that states a new quality");
            Field(scm.Body!["items"]![2]!, null, null, "a line the checklist did not have");
            Check(scm.Reads.Count == 1, "the checklist read already names the server");
        }
        var down = new Scm(true) { ReadMode = "down" };
        await Refused(down, """{"operation":"listUpdate","id":5,"name":"Kit","items":[{"itemId":17,"quantity":2,"price":3},{"itemId":18,"quantity":1,"price":4}]}""", "marketplace.offline");
        var twice = new Scm(true) { Quality = Exact, Twice = true };
        await Refused(twice, edit, "marketplace.listing_invalid");
        // Nothing to read back and no quality stated: nothing can be lost.
        var empty = new Scm(true) { NoItems = true };
        await Write(empty, """{"operation":"listUpdate","id":5,"name":"Kit","items":[{"itemId":17,"quantity":2,"price":3},{"itemId":18,"quantity":1,"price":4}]}""");
        Item(empty, null, null);
    }

    // SCM may answer with both fields for a while: the new key alone decides.
    private static async Task BothFieldsWrite()
    {
        const string spec = """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""";
        var scm = new Scm(true) { Both = true };
        await Write(scm, WithQuality);
        Item(scm, null, spec);
        scm = new Scm(true) { Both = true };
        await Write(scm, """{"operation":"update","id":"O1","quantity":3,"price":14.5,"expiryDays":14,"visible":false,"quality":702}""");
        Field(scm.Body!, null, spec, "edit");
        scm = new Scm(true) { Both = true, Quality = spec, OldQuality = ExactText };
        await Write(scm, """{"operation":"create","manifestId":5,"side":"sell","quantity":1,"price":9,"expiryDays":7,"visible":true,"location":"31"}""");
        Item(scm, null, spec);
    }

    private const string WithQuality = """{"operation":"create","itemId":17,"side":"sell","quantity":2,"price":12.5,"expiryDays":7,"visible":true,"location":"31","quality":702}""";

    // The old server drops an unknown field in silence, so a guess could publish a listing without its quality.
    private static async Task UnknownServer()
    {
        foreach (var mode in new[] { "down", "refused", "http" })
        {
            var scm = new Scm(true) { ReadMode = mode };
            // "offline" is the client's definite "nothing was sent"; any other code would read as an unconfirmed write.
            await Refused(scm, WithQuality, "marketplace.offline");
            Check(scm.Reads.Count == 1, "no second attempt: " + mode);
        }
        var signedOut = new Scm(true) { ReadMode = "signedOut" };
        await Refused(signedOut, WithQuality, "marketplace.sign_in_required");
        // Reads that succeed without an item row are not an outage: SCM's own templates are asked next.
        const string edit = """{"operation":"update","id":"O1","quantity":3,"price":14.5,"expiryDays":14,"visible":false,"quality":702}""";
        const string spec = """{"kind":"MATERIAL","mode":"EXACT","quality":702,"selfReported":true}""";
        foreach (var modern in new[] { false, true })
        {
            var asked = new Scm(modern) { EmptyMarket = true, Templates = true };
            await Write(asked, WithQuality);
            Item(asked, modern ? null : ExactText, modern ? spec : null);
            Check(asked.Reads.Count == 2, "market, then templates");
            asked = new Scm(modern) { NoItems = true, EmptyMarket = true, Templates = true };
            await Write(asked, edit);
            Field(asked.Body!, modern ? null : ExactText, modern ? spec : null, "an order without item rows");
        }
        foreach (var input in new[] { WithQuality, edit })
        {
            var silent = new Scm(true) { NoItems = true, EmptyMarket = true };
            await Refused(silent, input, "marketplace.quality_unknown");
        }
        var second = new Scm(true) { EmptyMarket = true, TemplatesDown = true };
        await Refused(second, WithQuality, "marketplace.offline");
        // Without a quality an empty market blocks nothing.
        var plain = new Scm(true) { EmptyMarket = true };
        await Write(plain, WithQuality.Replace(",\"quality\":702", ""));
        Item(plain, null, null);
    }

    // ---- replies for the before and after pictures ----

    /// <summary>Writes what the Host really forwards for an SCM before and after the change; the Flutter preview
    /// (market_quality_spec_preview_test.dart) only reads these files. The item names and unit prices are public orders
    /// kept from 2026-10-19; the bundle itself is put together from them.</summary>
    private static async Task WritePreviews(string folder)
    {
        Directory.CreateDirectory(folder);
        foreach (var modern in new[] { false, true })
        {
            var preview = new Preview(modern);
            using var reader = new ScmMarketplaceReader(new("https://catalog.invalid/"), preview);
            var uri = new Uri("https://catalog.invalid/");
            var client = new OAuthPkceClient(new ScmHttpClient(preview), new Vault(),
                new ScmOAuthOptions("fixture", uri, uri, uri, "desktop", "starbridge-api", "trade.write", "/callback"));
            var session = new ScmOAuthSession("fixture", "opaque", "Fixture", "synthetic", DateTimeOffset.UtcNow.AddHours(1), ["trade.read", "trade.write"]);
            var replies = new
            {
                search = BridgePayload.From(await reader.ReadAsync("search", 0, "FR-76", 0, 0, 1, default)),
                material = BridgePayload.From(await reader.ReadAsync("search", 0, "艾格瑞", 0, 0, 1, default)),
                order = BridgePayload.From(await reader.ReadAsync("order", 0, "CSDD0", 0, 0, 1, default)),
                listings = BridgePayload.From((await client.MarketplaceListingsAsync(session, Json("""{"operation":"read"}"""), () => true, default)).Data),
            };
            await File.WriteAllTextAsync(Path.Combine(folder, (modern ? "new" : "old") + ".json"), BridgePayload.From(replies).GetRawText());
        }
        Console.WriteLine("PASS marketplace quality previews written");
    }

    private sealed class Preview(bool modern) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var quality = modern ? New("null") : "\"qualityData\":null";
            var lines = "\"itemDetails\":[{\"itemId\":\"42502\",\"itemName\":\"王牌 截击者 头盔\",\"quantity\":2,\"unitPrice\":1000000," + quality +
                "},{\"itemId\":\"52161\",\"itemName\":\"DCHS-05 轨道定位计算板\",\"quantity\":1,\"unitPrice\":1000000," + quality + "}]";
            // Item 58569, its grades and listing 2207 (at least 922) are the example in SCM's own handover document.
            const string material = "\"qualityProfile\":{\"kind\":\"MATERIAL\",\"acquisition\":{\"mode\":\"QUANTIZED\",\"minQuality\":0,\"maxQuality\":1000,\"bands\":[" +
                "{\"mappedValue\":346},{\"mappedValue\":588},{\"mappedValue\":667},{\"mappedValue\":796},{\"mappedValue\":852},{\"mappedValue\":943},{\"mappedValue\":971},{\"mappedValue\":1000}]}," +
                "\"trade\":{\"inputMode\":\"QUANTIZED_SELECT\",\"allowUnset\":true}}";
            const string least = """{"type":"material","qualityMin":922}""";
            var data = request.RequestUri!.AbsolutePath switch
            {
                "/app-api/product/items/search-list" when request.RequestUri.Query.Contains(Uri.EscapeDataString("艾格瑞"), StringComparison.Ordinal) =>
                    "{\"total\":1,\"list\":[{\"id\":58569,\"itemName\":\"艾格瑞\"," + (modern ? material : """ "qualityInfo":"{\"type\":\"material\"}" """) + "}]}",
                "/app-api/product/items/search-list" => "{\"total\":1,\"list\":[{\"id\":1,\"itemName\":\"FR-76\",\"itemNameEn\":\"FR-76\"," +
                    (modern ? "\"qualityProfile\":{\"kind\":\"BLUEPRINT_PRODUCT\"}" : """ "qualityInfo":"{\"type\":\"blueprint\"}" """) + "}]}",
                "/app-api/sc/orders/get" => "{\"orderNumber\":\"CSDD0\",\"displayType\":2,\"creatorType\":1,\"status\":1,\"itemName\":\"清单\",\"remainingQuantity\":1,\"unitPrice\":" +
                    (modern ? "3000000," : "2000000,") + lines + "}",
                "/app-api/sc/orders/page-of-own" => "{\"total\":1,\"list\":[{\"orderNumber\":\"2207\",\"displayType\":1,\"creatorType\":0,\"status\":1," +
                    "\"itemName\":\"艾格瑞\",\"itemId\":58569,\"remainingQuantity\":1,\"itemDetails\":[{\"itemId\":58569,\"itemName\":\"艾格瑞\",\"quantity\":1," +
                    (modern ? New("""{"kind":"MATERIAL","mode":"MIN","qualityMin":922}""") + "," + material : Old(least)) + "}]}]}",
                "/app-api/sc/item-list/page" => "{\"total\":1,\"list\":[{\"id\":5,\"title\":\"清单\"," + lines + "}]}",
                _ => throw new HttpRequestException("not part of the preview"),
            };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"code\":0,\"data\":" + data + "}") });
        }
    }

    // ---- fixtures ----

    private static string Old(string text) => "\"qualityData\":" + JsonSerializer.Serialize(text);
    private static string New(string spec) => "\"qualitySpec\":" + spec;
    private static string Profile(string kind, string input) =>
        "\"qualityProfile\":{\"kind\":\"" + kind + "\",\"trade\":{\"inputMode\":\"" + input + "\",\"allowUnset\":true}}";
    private static JsonElement Json(string text) => JsonDocument.Parse(text).RootElement.Clone();
    private static void Check(bool ok, string reason) { if (!ok) throw new InvalidOperationException(reason); }

    private static void Same(JsonElement projected, string? expected, string reason)
    {
        Check(!projected.TryGetProperty("qualitySpec", out _), reason + ": the client only knows qualityData");
        var actual = projected.TryGetProperty("qualityData", out var value) && value.ValueKind != JsonValueKind.Null ? value : (JsonElement?)null;
        if (expected is null) { Check(actual is null, reason + ": expected none, got " + actual); return; }
        Check(actual is { ValueKind: JsonValueKind.String } && JsonNode.DeepEquals(JsonNode.Parse(actual.Value.GetString()!), JsonNode.Parse(expected)),
            reason + ": got " + (actual?.GetRawText() ?? "none"));
    }

    /// <summary>The first item line of the write carries exactly this field, or neither.</summary>
    private static void Item(Scm scm, string? text, string? spec) => Field(scm.Body!["items"]![0]!, text, spec, "item line");
    private static void Field(JsonNode row, string? text, string? spec, string reason)
    {
        var fields = row.AsObject();
        Check(fields.ContainsKey("qualityData") == text is not null, reason + ": old field presence in " + row.ToJsonString());
        Check(fields.ContainsKey("qualitySpec") == spec is not null, reason + ": new field presence in " + row.ToJsonString());
        if (text is not null) Check(JsonNode.DeepEquals(JsonNode.Parse(fields["qualityData"]!.GetValue<string>()), JsonNode.Parse(text)), reason + ": " + row.ToJsonString());
        if (spec is not null) Check(JsonNode.DeepEquals(fields["qualitySpec"], JsonNode.Parse(spec)), reason + ": " + row.ToJsonString());
    }

    private static async Task Write(Scm scm, string input)
    {
        await Send(scm, input);
        Check(scm.Writes == 1, "exactly one write");
    }
    private static async Task Refused(Scm scm, string input, string code)
    {
        try { await Send(scm, input); throw new InvalidOperationException("expected " + code); }
        catch (AccountBridgeHostException e) { Check(e.Code == code, "expected " + code + ", got " + e.Code); }
        Check(scm.Writes == 0, "nothing may be written");
    }
    private static async Task Send(Scm scm, string input)
    {
        var uri = new Uri("https://fixture.invalid/");
        var client = new OAuthPkceClient(new ScmHttpClient(scm), new Vault(),
            new ScmOAuthOptions("fixture", uri, uri, uri, "desktop", "starbridge-api", "trade.write", "/callback"));
        var session = new ScmOAuthSession("fixture", "opaque", "Fixture", "synthetic", DateTimeOffset.UtcNow.AddHours(1), ["trade.read", "trade.write"]);
        await client.MarketplaceListingsAsync(session, Json(input), () => true, default);
    }

    /// <summary>SCM before or after the change. The new one always writes the key qualitySpec on an item row.</summary>
    private sealed class Scm(bool modern) : HttpMessageHandler
    {
        internal string Quality = "null", ReadMode = "";
        internal string? OldQuality;
        internal int Creator = 1, Writes;
        internal bool EmptyFirst, NoItems, Both, Twice, EmptyMarket, Templates, TemplatesDown;
        internal JsonNode? Body;
        internal readonly List<string> Reads = [];

        private string Row(int id) => "{\"itemId\":" + id + ",\"quantity\":1,\"unitPrice\":3," +
            (modern ? New(Quality) + (Both ? "," : "") : "") + (modern && !Both ? "" : "\"qualityData\":" + JsonSerializer.Serialize(OldQuality)) + "}";

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.PathAndQuery;
            if (request.Method != HttpMethod.Get)
            {
                Writes++;
                Body = JsonNode.Parse(await request.Content!.ReadAsStringAsync(token));
                return Reply("true");
            }
            Reads.Add(path);
            if (ReadMode == "down") throw new HttpRequestException("fixture");
            if (ReadMode == "http") return new(HttpStatusCode.InternalServerError) { Content = new StringContent("{}") };
            if (ReadMode == "refused") return Reply("null", 500);
            if (ReadMode == "signedOut") return Reply("null", 401);
            if (path.StartsWith("/app-api/sc/orders/page?", StringComparison.Ordinal))
                return Reply(EmptyMarket ? """{"total":0,"list":[]}"""
                    : "{\"total\":2,\"list\":[" + (EmptyFirst ? "{\"itemDetails\":[]},{}," : "") + "{\"itemDetails\":[" + Row(1) + "]}]}");
            if (path.StartsWith("/app-api/sc/orders/get?", StringComparison.Ordinal))
                return Reply("{\"orderNumber\":\"O1\",\"displayType\":1,\"creatorType\":" + Creator + ",\"itemDetails\":[" + (NoItems ? "" : Row(17)) + "]}");
            if (path.StartsWith("/app-api/sc/item-list/get?", StringComparison.Ordinal))
                return Reply("{\"id\":5,\"itemDetails\":[" + (NoItems ? "" : Row(17) + "," + Row(Twice ? 17 : 18)) + "]}");
            if (path == "/app-api/sc/item-list-template/system-templates")
                return TemplatesDown ? throw new HttpRequestException("fixture")
                    : Reply(Templates ? "[{\"id\":1,\"itemDetails\":[]},{\"id\":2,\"itemDetails\":[" + Row(1) + "]}]" : "[]");
            throw new InvalidOperationException("Unexpected read " + path);
        }
        private static HttpResponseMessage Reply(string data, int code = 0) => new(HttpStatusCode.OK)
        { Content = new StringContent("{\"code\":" + code + ",\"data\":" + data + "}") };
    }

    private sealed class Catalog(bool modern) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var data = request.RequestUri!.AbsolutePath.EndsWith("items/get", StringComparison.Ordinal)
                ? "{\"categoryId\":12," + (modern ? Profile("MATERIAL", "OPTIONAL_EXACT") : """ "qualityInfo":"{\"type\":\"material\"}" """) + "}"
                : "{\"total\":1,\"list\":[{\"unitPrice\":100,\"itemDetails\":[{\"itemId\":17," + (modern ? New(Exact) : Old(ExactText)) + "}]}]}";
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"code\":0,\"data\":" + data + "}") });
        }
    }

    private sealed class Search : HttpMessageHandler
    {
        internal string? Last;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Last = request.RequestUri!.PathAndQuery;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""
                {"code":0,"data":{"total":2,"list":[{"id":1,"itemName":"Gold","tradable":true,"qualityProfile":{"kind":"MATERIAL",
                "acquisition":{"mode":"QUANTIZED","bands":[{"mappedValue":700}]},"trade":{"inputMode":"QUANTIZED_SELECT","allowUnset":true}}},
                {"id":2,"itemName":"Resource","tradable":false,"qualityProfile":null}]}}
                """) });
        }
    }

    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }
}
