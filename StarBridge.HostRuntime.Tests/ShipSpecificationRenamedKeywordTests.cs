using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Ships;
using StarBridge.HostRuntime.Ships;

// SCM respelled every vehicle key on 2026-12 ("ANVL_Carrack" became "Ship.anvl-carrack")
// and reshaped the detail reply. Both spellings and both shapes must keep working.
internal static class ShipSpecificationRenamedKeywordTests
{
    private sealed record Row(long Id, string Name, string Keyword);
    private sealed record Local(string Runtime, string Name);

    // Paint and reproduction rows that were deliberately approved to read another model's parameters.
    private static readonly HashSet<string> Approved = new(StringComparer.Ordinal) {
        "ARGO_Mole_Carbon", "ARGO_Mole_Talus", "ANVL_Valkyrie_CitizenCon", "CNOU_Mustang_Alpha_CitizenCon2018",
        // SCM keeps one record, under the VNCL key, for each Esperia reproduction.
        "ESPR_Blade", "ESPR_Glaive", "ESPR_Stinger" };

    internal static async Task Run()
    {
        await RenamedCarrack();
        await EarlierShapeWins();
        await PartialReplies();
        await EveryIdentity();
        await MixedSpellings();
        await PinnedRecords();
        await UnreadableIdentity();
        await UnreadableCatalogueKey();
        await UnreasonableNumbers();
        await Replicas();
        await NotFoundIsNotFailure();
        Console.WriteLine("PASS SCM renamed vehicle keys: both spellings, 308 identities, reshaped detail, notFound apart from failure");
    }

    private static async Task RenamedCarrack()
    {
        using var reader = Reader(new Source(Rows()) { Detail = CarrackDetail });
        var ship = await reader.ReadAsync("Anvil Carrack", false, default);
        Check(ship.State == "ready" && ship.DataVersion == "5.0.0-LIVE.13468618", "renamed Carrack resolves");
        var fields = ship.Groups!.SelectMany(g => g.Fields).ToDictionary(f => f.Key, f => f.Value);
        foreach (var (key, value) in new[] {
            ("mass", "3275858"), ("cargo", "456"), ("length", "126"), ("width", "74"), ("height", "30"),
            ("flight.speed.scm", "140"), ("flight.speed.max", "1050"), ("flight.maneuvering.pitch", "16"),
            ("flight.maneuvering.yaw", "16"), ("flight.maneuvering.roll", "30"), ("hullHealth", "88000"),
            ("armor.health", "74800"), ("hydrogenFuel", "40.6"), ("quantum.fuelCapacity", "20.9"),
            ("signal.crossSection.x", "26620"), ("signal.crossSection.y", "10428"), ("signal.crossSection.z", "44000") })
            Check(fields.GetValueOrDefault(key) == value, $"Carrack {key} is {value}, was {fields.GetValueOrDefault(key) ?? "absent"}");
        Check(fields.Count == 17, "nothing is invented for facts the new reply no longer carries");
        Check(ship.Groups!.All(g => g.Fields.Count > 0) && ship.Groups!.All(g => g.Key != "weapons") &&
            ship.Components!.Count == 0, "blocks without data are left out, not sent as empty or zero");
    }

    // Only the Carrack reply was seen in the new shape. Whatever another ship lacks or spells
    // differently costs that one line, never the ship.
    private static async Task PartialReplies()
    {
        async Task<ShipSpecifications> Read(string attributes, long id = 54715, string model = "AEGS_Avenger_Titan",
            string key = "Ship.aegs-avenger-titan")
        {
            using var reader = Reader(new Source([new(id, "Vehicle", key)]) { Attributes = attributes });
            return await reader.ReadAsync(model, false, default);
        }
        static string[] Facts(ShipSpecifications ship) =>
            ship.Groups!.SelectMany(g => g.Fields).Select(f => f.Key + "=" + f.Value).Order(StringComparer.Ordinal).ToArray();
        var full = JsonNode.Parse(CarrackDetail)!["extendedAttrs"]!.AsObject();
        var all = Facts(await Read(full.ToJsonString()));
        Check(all.Length == 17, "the sample carries 17 facts");
        foreach (var (name, own) in new[] { ("mass", "mass"), ("cargo", "cargo"), ("hullHealth", "hullHealth"),
            ("armor", "armor.health"), ("hydrogenFuel", "hydrogenFuel"), ("quantum", "quantum.fuelCapacity"),
            ("dimensions", "length width height"), ("flight", "flight.speed.scm flight.speed.max flight.maneuvering.pitch flight.maneuvering.yaw flight.maneuvering.roll"),
            ("signal", "signal.crossSection.x signal.crossSection.y signal.crossSection.z"), ("role", ""), ("size", ""), ("type", "") })
        {
            var left = all.Where(fact => !own.Split(' ').Contains(fact.Split('=')[0])).ToArray();
            Check(left.Length == 17 - own.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length, $"{name} owns {own}");
            foreach (var other in new JsonNode?[] { null, "unknown", new JsonArray(), -1 })
            {
                var attrs = full.DeepClone().AsObject();
                attrs.Remove(name);
                Check(Facts(await Read(attrs.ToJsonString())).SequenceEqual(left), $"without {name} the rest stays");
                attrs[name] = other?.DeepClone();
                var ship = await Read(attrs.ToJsonString());
                Check(ship.State == "ready" && Facts(ship).SequenceEqual(left),
                    $"{name} as {other?.ToJsonString() ?? "null"} costs its own lines only");
                Check(ship.Groups!.All(g => g.Fields.Count > 0), "no empty block is sent");
            }
        }
        foreach (var attributes in new[] { "{}", "null" })
        {
            var bare = await Read(attributes);
            Check(bare.State == "ready" && bare.Groups!.Count == 0 && bare.Components!.Count == 0,
                "a known ship without any facts is still found");
        }
        foreach (var malformed in new[] { "[]", "\"none\"", "7" })
            await Fails(() => Read(malformed), $"a malformed reply was accepted: {malformed}");
        Row[] single = [new(54715, "Avenger Titan", "Ship.aegs-avenger-titan")];
        using var absent = Reader(new Source(single) { Change = item => item.Remove("extendedAttrs") });
        var empty = await absent.ReadAsync("AEGS_Avenger_Titan", false, default);
        Check(empty.State == "ready" && empty.Groups!.Count == 0, "a reply without the facts block is still that ship");
        using var armor = Reader(new Source(single) { Change = item => { item["itemType"] = 2; item.Remove("extendedAttrs"); } });
        await Fails(() => armor.ReadAsync("AEGS_Avenger_Titan", false, default), "an item that is no vehicle was accepted");
        foreach (var (model, id, key, role) in new[] { ("600i Explorer", 54812L, "Ship.orig-600i", "Expedition"),
            ("600i Touring", 54882L, "Ship.orig-600i-touring", "Luxury Touring") })
        {
            Check((await Read("""{"cargo":1}""", id, model, key)).State == "ready", $"{model} without a role keeps its verified record");
            Check((await Read($$"""{"role":"{{role}}"}""", id, model, key)).State == "ready", $"{model} with its role is read");
            await Fails(() => Read("""{"role":"Racing"}""", id, model, key), $"{model} accepted another role");
            await Fails(() => Read("""{"cargo":1}""", id + 100000, model, key), $"{model} accepted an unverified record");
        }
    }

    // A reply may carry both shapes while SCM moves over. A real earlier value stays, zero included.
    private static async Task EarlierShapeWins()
    {
        async Task<string?> Speed(string flight)
        {
            using var reader = Reader(new Source([new(54732, "Carrack", "Ship.anvl-carrack")]) { SecondKeyword = "ANVL_Carrack",
                Attributes = $$"""{"mass":1,"flight":{{flight}}}""" });
            var ship = await reader.ReadAsync("ANVL_Carrack", false, default);
            return ship.Groups!.SelectMany(g => g.Fields).SingleOrDefault(f => f.Key == "flight.speed.scm")?.Value;
        }
        Check(await Speed("""{"speed":{"scm":120},"scmSpeed":140}""") == "120", "the earlier value is kept");
        Check(await Speed("""{"speed":{"scm":0},"scmSpeed":140}""") == null, "an earlier zero speed is neither shown nor replaced by a guess");
        Check(await Speed("""{"speed":{"scm":null},"scmSpeed":140}""") == "140", "an empty earlier value gives way");
        Check(await Speed("""{"speed":{"scm":null},"scmSpeed":null}""") is null, "empty in both shapes stays absent");
    }

    private static async Task EveryIdentity()
    {
        var rows = Rows();
        Check(rows.Length == 308 && rows.Select(r => Key(r.Keyword)).Distinct().Count() == 308, "308 distinct public identities");
        var byKey = rows.ToDictionary(r => Key(r.Keyword));
        using var reader = Reader(new Source(rows));
        var owners = new Dictionary<long, string>();
        var exact = 0;
        foreach (var local in Locals())
        {
            var result = await reader.ReadAsync(local.Runtime, false, default);
            var expected = byKey.GetValueOrDefault(Key(local.Runtime));
            if (expected is not null)
            {
                exact++;
                Check(result.State == "ready", $"{local.Runtime} has an SCM record but was {result.State}");
                Check(Mass(result) == expected.Id, $"{local.Runtime} read record {Mass(result)}, not {expected.Id}");
            }
            if (result.State != "ready" || Approved.Contains(local.Runtime)) continue;
            Check(owners.TryAdd(Mass(result), local.Runtime),
                $"{local.Runtime} and {owners[Mass(result)]} are different ships reading one record");
        }
        Check(exact == 249, $"249 client ships share an exact identity, was {exact}");
    }

    private static async Task MixedSpellings()
    {
        Row[] Carrack(string keyword) => [new(54732, "Carrack", keyword), new(54801, "Carrack Expedition", "Ship.anvl-carrack-expedition")];
        foreach (var (list, detail, field) in new[] {
            ("ANVL_Carrack", "ANVL_Carrack", "keyWord"), ("Ship.anvl-carrack", "Ship.anvl-carrack", "pgSourceKey"),
            ("ANVL_Carrack", "Ship.anvl-carrack", "pgSourceKey"), ("Ship.anvl-carrack", "ANVL_Carrack", "keyWord") })
        {
            using var reader = Reader(new Source(Carrack(list)) { DetailKeyword = detail, DetailField = field });
            var result = await reader.ReadAsync("ANVL_Carrack", false, default);
            Check(result.State == "ready" && Mass(result) == 54732, $"list {list} with detail {detail} resolves the same ship");
        }
        // The verified runtime renames, in the new spelling.
        using var renamed = Reader(new Source(Rows()));
        foreach (var (model, id) in new[] { ("CRUS_A1_Spirit", 54854L), ("CRUS_C1_Spirit", 54778L),
            ("ANVL_C8R_Pisces_Rescue", 54741L), ("ARGO_MPUV_Tractor", 54770L), ("ARGO_MPUV", 54796L),
            ("F7A Hornet Mk I", 54918L), ("F7A Hornet Mk II", 54935L), ("Aurora Mk I CL", 54928L), ("600i Touring", 54882L),
            ("Argo Mole Carbon Edition", 54776L), ("Carrack w/C8X", 54732L), ("Carrack Expedition w/C8X", 54801L), ("Skylark", 58243L) })
        {
            var result = await renamed.ReadAsync(model, false, default);
            Check(result.State == "ready" && Mass(result) == id, $"{model} reads record {id}, was {result.State}");
        }
    }

    // SCM 5.0 lists these ships only under a longer key. Each is accepted by id and key together.
    private static async Task PinnedRecords()
    {
        var rows = Rows();
        using var stored = Reader(new Source(rows));
        foreach (var (runtime, name, id, plain) in new[] {
            ("AEGS_Hammerhead", "Hammerhead", 57614L, "AEGS_Hammerhead"),
            ("RSI_Constellation_Andromeda", "Constellation Andromeda", 58235L, "RSI_Constellation_Andromeda"),
            ("RSI_Constellation_Aquila", "Constellation Aquila", 58237L, "RSI_Constellation_Aquila"),
            ("RSI_Constellation_Phoenix", "Constellation Phoenix", 58240L, "RSI_Constellation_Phoenix"),
            ("RSI_Constellation_Taurus", "Constellation Taurus", 58241L, "RSI_Constellation_Taurus"),
            ("CRUS_E1_Spirit", "E1 Spirit", 59042L, "CRUS_E1_Spirit"), ("CRUS_Starliner", "Genesis", 59043L, "CRUS_Starliner") })
        {
            var row = rows.Single(r => r.Id == id);
            foreach (var model in new[] { runtime, name })
            {
                var result = await stored.ReadAsync(model, false, default);
                Check(result.State == "ready" && Mass(result) == id, $"{model} reads record {id}, was {result.State}");
            }
            using var movedId = Reader(new Source([row with { Id = id + 100000 }]));
            Check((await movedId.ReadAsync(runtime, false, default)).State == "notFound", $"{runtime} accepted the key under another id");
            using var movedKey = Reader(new Source([row with { Keyword = row.Keyword + "-showdown" }]));
            Check((await movedKey.ReadAsync(runtime, false, default)).State == "notFound", $"{runtime} accepted the id under another key");
            using var changed = Reader(new Source([row]) { DetailKeyword = row.Keyword + "-showdown" });
            await Fails(() => changed.ReadAsync(runtime, false, default), $"{runtime} accepted another ship's detail");
            using var both = Reader(new Source([row, new(1, name, plain)]));
            Check(Mass(await both.ReadAsync(runtime, false, default)) == 1, $"{runtime} prefers its plain key");
        }
        // No general rule about suffixes: neighbours and other editions keep reading nothing.
        foreach (var model in new[] { "AEGS_Hammerhead_Showdown", "RSI_Constellation_Phoenix_Emerald",
            "RSI_Constellation_Taurus_Collector_Military", "RSI_Ursa_Rover_Survey" })
            Check((await stored.ReadAsync(model, false, default)).State == "notFound", $"{model} is another edition");
        using var suffix = Reader(new Source([new(2, "Arrow", "Ship.anvl-arrow-gs")]));
        Check((await suffix.ReadAsync("ANVL_Arrow", false, default)).State == "notFound", "a GS key was stripped in general");
    }

    // An identity that cannot be read is not the same as one that was left out.
    private static async Task UnreadableIdentity()
    {
        var bad = new JsonNode[] { new JsonArray("Luxury Touring"), 7, new JsonObject(), "a\u0001b", new string('x', 300), "   ", "", "Expedition\n",
            "Expedition" + new string(' ', 300) };
        foreach (var value in bad)
        {
            using var role = Reader(new Source([new(54812, "600i", "Ship.orig-600i")]) {
                Change = item => item["extendedAttrs"]!["role"] = value.DeepClone() });
            await Fails(() => role.ReadAsync("600i Explorer", false, default), $"role {value.ToJsonString()} was taken as absent");
            using var original = Reader(new Source([new(54873, "Blade", "Ship.vncl-blade")]) {
                Change = item => item["extendedAttrs"]!["originalName"] = value.DeepClone() });
            await Fails(() => original.ReadAsync("Blade", false, default), $"originalName {value.ToJsonString()} was taken as absent");
            foreach (var field in new[] { "keyWord", "pgSourceKey" })
            {
                using var second = Reader(new Source([new(1, "Carrack", "Ship.anvl-carrack")]) {
                    DetailField = field == "keyWord" ? "pgSourceKey" : "keyWord", Change = item => item[field] = value.DeepClone() });
                await Fails(() => second.ReadAsync("ANVL_Carrack", false, default), $"{field} {value.ToJsonString()} was taken as absent");
            }
        }
        using var absent = Reader(new Source([new(1, "Carrack", "Ship.anvl-carrack")]) { Change = item => item["keyWord"] = null });
        Check((await absent.ReadAsync("ANVL_Carrack", false, default)).State == "ready", "a null old key does not hide the new one");
    }

    // A listed key that cannot be read never turns into a match by name, and spoils no other ship.
    private static async Task UnreadableCatalogueKey()
    {
        foreach (var value in new JsonNode[] { new JsonArray("Ship.x"), 7, new JsonObject(), "", "a\u0001b", new string('x', 300) })
        foreach (var (model, id, name, second) in new[] {
            ("AEGS_Hammerhead", 57614L, "Hammerhead", "Hammerhead"), ("AEGS_Hammerhead", 99999L, "Hammerhead", "Hammerhead"),
            ("ANVL_Carrack", 1L, "Carrack", "Carrack"), ("600i Explorer", 54812L, "600i", "600i") })
        {
            using var reader = Reader(new Source([new(id, name, "Ship.any"), new(54838, "Gladius", "Ship.aegs-gladius")]) {
                DetailField = "unrelated", ListChange = row => { if (row["id"]!.GetValue<long>() == id) row["keyWord"] = value.DeepClone(); } });
            await Fails(() => reader.ReadAsync(model, false, default), $"{model} {id} was matched by name over {value.ToJsonString()}");
            using var other = Reader(new Source([new(id, name, "Ship.any"), new(54838, "Gladius", "Ship.aegs-gladius")]) {
                ListChange = row => { if (row["id"]!.GetValue<long>() == id) row["keyWord"] = value.DeepClone(); } });
            Check((await other.ReadAsync("AEGS_Gladius", false, default)).State == "ready", "one unreadable key hides no other ship");
        }
        // A name that cannot be read costs at most its own ship; a readable key still identifies it.
        foreach (var value in new JsonNode?[] { null, new JsonArray("Hammerhead"), 7, "", new string('x', 300) })
        {
            Row[] rows = [new(57614, "Hammerhead", "Ship.aegs-hammerhead-gs"), new(54838, "Gladius", "Ship.aegs-gladius")];
            void Spoil(JsonObject row, bool key)
            {
                if (row["id"]!.GetValue<long>() != 57614) return;
                row["itemNameEn"] = value?.DeepClone();
                if (key) row["keyWord"] = null;
            }
            using var named = Reader(new Source(rows) { ListChange = row => Spoil(row, false) });
            Check((await named.ReadAsync("AEGS_Gladius", false, default)).State == "ready", "one unreadable name hides no other ship");
            Check(Mass(await named.ReadAsync("AEGS_Hammerhead", false, default)) == 57614, "a readable key needs no name");
            using var anonymous = Reader(new Source(rows) { ListChange = row => Spoil(row, true) });
            Check((await anonymous.ReadAsync("AEGS_Gladius", false, default)).State == "ready", "one anonymous record hides no other ship");
            await Fails(() => anonymous.ReadAsync("AEGS_Hammerhead", false, default), "an anonymous record under a verified id was taken as absent");
        }
        // Names without a letter or digit are all alike once normalised: they never match.
        foreach (var listed in new JsonNode?[] { null, "", "***" })
            foreach (var model in new[] { "---", "·", "—" })
            {
                using var blank = Reader(new Source([new(54838, "Gladius", "Ship.aegs-gladius")]) {
                    ListChange = row => row["itemNameEn"] = listed?.DeepClone(), Change = item => item["itemNameEn"] = listed?.DeepClone() });
                Check((await blank.ReadAsync(model, false, default)).State == "notFound", $"{model} was matched to a record named {listed?.ToJsonString() ?? "null"}");
            }
        using var nameless = Reader(new Source([new(99999, "Hammerhead", "Ship.any")]) {
            DetailField = "unrelated", ListChange = row => row["keyWord"] = null });
        Check((await nameless.ReadAsync("AEGS_Hammerhead", false, default)).State == "notFound", "a pinned ship was matched by name alone");
    }

    // Every place but the Carrack's is inferred, so a number that no ship can have is not shown.
    private static async Task UnreasonableNumbers()
    {
        async Task<string> Read(string attributes)
        {
            using var reader = Reader(new Source([new(54732, "Carrack", "Ship.anvl-carrack")]) { Attributes = attributes });
            return string.Join(";", (await reader.ReadAsync("ANVL_Carrack", false, default)).Groups!
                .SelectMany(g => g.Fields).Select(f => f.Key + "=" + f.Value));
        }
        // The largest real ones stay: Hull E cargo, a capital ship's length and mass, the fastest quantum drive.
        Check(await Read("""{"mass":2500000000,"cargo":98304,"dimensions":{"length":990},"quantum":{"speed":283000000}}""") ==
            "mass=2500000000;cargo=98304;length=990;quantum.speed=283000000", "real extremes are kept");
        foreach (var (name, limit) in new[] { ("mass", "10000000001"), ("cargo", "200001"), ("crew", "1001"), ("length", "2001"),
            ("hullHealth", "10000000001"), ("hydrogenFuel", "10000000001"), ("missiles", "10001") })
            foreach (var number in new[] { limit, "-1", "-0.5", "1e40", "\"12\"", "true", "{}", "[12]" })
                Check(await Read($$"""{"{{name}}":{{number}},"width":74}""") == "width=74", $"{name} {number} was shown");
        foreach (var nested in new[] { "scmSpeed", "navSpeed", "pitch", "yaw", "roll" })
            foreach (var number in new[] { "0", "-1", "5001", "{}" })
                Check(await Read($$"""{"flight":{"{{nested}}":{{number}}},"width":74}""") == "width=74", $"{nested} {number} was shown");
        foreach (var name in new[] { "mass", "length", "height", "crew", "hullHealth", "hydrogenFuel" })
            Check(await Read($$"""{"{{name}}":0,"width":74}""") == "width=74", $"{name} 0 was shown");
        foreach (var tiny in new[] { "0.00001", "0.00004" })
            Check(await Read($$"""{"mass":{{tiny}},"cargo":{{tiny}},"width":74}""") == "width=74", $"{tiny} was rounded to a zero");
        Check(await Read("""{"crew":2.5,"missiles":0.5,"width":74}""") == "width=74", "half a person was shown");
        // A fighter carries no cargo and no missiles: that zero is a fact.
        Check(await Read("""{"cargo":0,"missiles":0}""") == "cargo=0;missiles=0", "a true zero is kept");
        // Another place than the Carrack's is not guessed at.
        Check(await Read("""{"weight":1,"cargo":{"scu":456},"flight":{"speeds":{"scm":140}},"size":{"length":126},"width":74}""") == "width=74",
            "a value in an unknown place was shown");
    }

    private static async Task Replicas()
    {
        foreach (var (model, id, keyword) in new[] { ("Blade", 54873L, "Ship.vncl-blade"),
            ("Glaive", 54841L, "Ship.vncl-glaive"), ("Stinger", 54764L, "Ship.vncl-stinger") })
        {
            // The new reply has no originalName; the record that was verified by it is still the same one.
            using var same = Reader(new Source([new(id, model, keyword)]));
            Check((await same.ReadAsync(model, false, default)).State == "ready", $"{model} keeps its verified record");
            using var other = Reader(new Source([new(id + 100000, model, keyword)]));
            await Fails(() => other.ReadAsync(model, false, default), $"{model} accepted an unverified record");
            using var vanduul = Reader(new Source([new(id, model, keyword)]) { OriginalName = "Vanduul " + model });
            await Fails(() => vanduul.ReadAsync(model, false, default), $"{model} accepted another original identity");
        }
    }

    private static async Task NotFoundIsNotFailure()
    {
        using var neighbours = Reader(new Source([new(1, "Carrack", "Ship.anvl-carrack-bis2950"),
            new(2, "Carrack", "Vehicle.anvl-carrack"), new(3, "Carrack", "Ship.anvl-carrack-expedition")]));
        Check((await neighbours.ReadAsync("ANVL_Carrack", false, default)).State == "notFound",
            "an edition or an unknown key family is never taken for the ship itself");
        using var twice = Reader(new Source([new(1, "Carrack", "Ship.anvl-carrack"), new(2, "Carrack", "ANVL_Carrack")]));
        Check((await twice.ReadAsync("ANVL_Carrack", false, default)).State == "ambiguous", "two records of one ship are not picked from");
        Row[] one = [new(1, "Carrack", "Ship.anvl-carrack")];
        using var changed = Reader(new Source(one) { DetailKeyword = "Ship.anvl-arrow" });
        await Fails(() => changed.ReadAsync("ANVL_Carrack", false, default), "another ship's detail was accepted");
        using var unnamed = Reader(new Source(one) { DetailField = "unrelated" });
        await Fails(() => unnamed.ReadAsync("ANVL_Carrack", false, default), "a detail without identity was accepted");
        using var disagreeing = Reader(new Source(one) { SecondKeyword = "ANVL_Arrow" });
        await Fails(() => disagreeing.ReadAsync("ANVL_Carrack", false, default), "a detail naming two ships was accepted");
        using var down = Reader(new Source(one) { Down = true });
        await Fails(() => down.ReadAsync("ANVL_Carrack", false, default), "an unreachable service was reported as not found");
    }

    /// <summary>Diagnostic listing, from the stored list only: which client ships and SCM records have no counterpart.</summary>
    internal static async Task Report(string catalogPath)
    {
        var rows = Rows();
        var names = ShipNameIndex.Parse(Pack(), File.ReadAllText(catalogPath));
        using var reader = new ScmShipSpecificationReader(new("https://catalog.invalid/"), new Source(rows), names: names);
        var lines = File.ReadAllLines(catalogPath);
        var column = Array.IndexOf(lines[0].TrimStart('\uFEFF').TrimEnd('\r').Split('\t'), "英文飞船名");
        var models = lines.Skip(1).Select(l => l.Split('\t')).Where(c => c.Length > column).Select(c => c[column].Trim()).Where(n => n.Length > 0);
        var read = new HashSet<long>();
        foreach (var (scope, inputs) in new[] { ("名称包", Locals().Select(l => l.Runtime)), ("船只目录", models) })
        {
            var missing = new List<string>(); var ready = 0;
            foreach (var model in inputs.Distinct())
            {
                var result = await reader.ReadAsync(model, false, default);
                if (result.State == "ready") { ready++; read.Add(Mass(result)); }
                else missing.Add($"{model} [{result.State}]");
            }
            Console.WriteLine($"{scope}: 对得上 {ready}，对不上 {missing.Count}\n  " + string.Join("\n  ", missing));
        }
        var unread = new List<Row>(); var byName = 0;
        foreach (var row in rows.Where(r => !read.Contains(r.Id)))
        {
            var result = await reader.ReadAsync(row.Name, false, default);
            if (result.State == "ready" && Mass(result) == row.Id) byName++; else unread.Add(row);
        }
        Console.WriteLine($"SCM 308: 客户端有这艘 {read.Count}，只能按它自己的名字对上 {byName}，对不上 {unread.Count}\n  " +
            string.Join("\n  ", unread.Select(r => $"{r.Id} {r.Keyword} | {r.Name}")));
    }

    private static ScmShipSpecificationReader Reader(Source source) => new(new("https://catalog.invalid/"), source);
    private static long Mass(ShipSpecifications value) =>
        long.Parse(value.Groups!.SelectMany(g => g.Fields).Single(f => f.Key == "mass").Value);
    private static string Key(string value) => string.Concat((value.StartsWith("Ship.") ? value[5..] : value)
        .Where(char.IsLetterOrDigit)).ToUpperInvariant();
    private static string Pack()
    {
        using var reader = new StreamReader(typeof(ShipNameIndex).Assembly.GetManifestResourceStream("StarBridge.ShipNamePack.json")!);
        return reader.ReadToEnd();
    }
    private static Local[] Locals()
    {
        using var pack = JsonDocument.Parse(Pack());
        return pack.RootElement.GetProperty("entries").EnumerateArray().Select(e =>
            new Local(e.GetProperty("runtimeId").GetString()!, e.GetProperty("englishName").GetString()!)).ToArray();
    }
    // Public id, English name and key of every vehicle, as SCM listed them on 2026-12-23.
    private static Row[] Rows()
    {
        using var stream = typeof(ShipSpecificationRenamedKeywordTests).Assembly.GetManifestResourceStream("Scm.vehicle-identities.json")!;
        using var list = JsonDocument.Parse(stream);
        return list.RootElement.EnumerateArray().Select(r => new Row(r.GetProperty("id").GetInt64(),
            r.GetProperty("itemNameEn").GetString()!, r.GetProperty("keyWord").GetString()!)).ToArray();
    }

    // The public Carrack reply of 2026-12-23, without price and trade fields.
    private const string CarrackDetail = """
        {"pgSourceKey":"Ship.anvl-carrack","pgDomain":"vehicle","id":54732,"itemName":"Carrack","itemNameEn":"Carrack","itemType":1,
         "dataVersion":"5.0.0-LIVE.13468618","extendedAttrs":{"type":"Ship","manufacturer":"Anvil Aerospace","mass":3275858.0,
         "role":"Expedition","size":5,"cargo":456,"hullHealth":88000,"armor":{"health":74800},"hydrogenFuel":40.6,
         "quantum":{"fuelCapacity":20.9},"dimensions":{"length":126.0,"width":74.0,"height":30.0},
         "flight":{"scmSpeed":140,"navSpeed":1050,"pitch":16.0,"roll":30.0,"yaw":16.0},
         "signal":{"crossSection":{"x":26620,"y":10428,"z":44000}}}}
        """;

    private sealed class Source(Row[] rows) : HttpMessageHandler
    {
        internal string? Attributes, Detail, DetailKeyword, SecondKeyword, OriginalName;
        internal string DetailField = "pgSourceKey";
        internal bool Down;
        internal Action<JsonObject>? Change, ListChange;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (Down) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
            var query = System.Web.HttpUtility.ParseQueryString(request.RequestUri!.Query);
            var path = request.RequestUri.AbsolutePath;
            JsonNode data;
            if (path.EndsWith("search-list"))
            {
                var size = int.Parse(query["pageSize"]!);
                data = new JsonObject { ["total"] = rows.Length, ["list"] = new JsonArray(rows
                    .Skip((int.Parse(query["pageNo"]!) - 1) * size).Take(size)
                    .Select(r => (JsonNode)new JsonObject { ["id"] = r.Id, ["itemNameEn"] = r.Name }).ToArray()) };
            }
            else if (path.EndsWith("warehouse-profiles"))
            {
                var ids = query["ids"]!.Split(',').Select(long.Parse).ToHashSet();
                data = new JsonArray(rows.Where(r => ids.Contains(r.Id)).Select(r => (JsonNode)new JsonObject {
                    ["id"] = r.Id, ["itemNameEn"] = r.Name, ["keyWord"] = r.Keyword }).ToArray());
                foreach (var row in data.AsArray()) ListChange?.Invoke(row!.AsObject());
            }
            else if (Detail is not null) data = JsonNode.Parse(Detail)!;
            else
            {
                var row = rows.Single(r => r.Id == long.Parse(query["id"]!));
                // The id travels as the mass, so a test can tell which record was read.
                var attrs = new JsonObject { ["mass"] = row.Id };
                if (row.Id == 54812) attrs["role"] = "Expedition";
                if (row.Id == 54882) attrs["role"] = "Luxury Touring";
                if (OriginalName is not null) attrs["originalName"] = OriginalName;
                var item = new JsonObject { ["id"] = row.Id, ["itemType"] = 1, ["itemNameEn"] = row.Name,
                    [DetailField] = DetailKeyword ?? row.Keyword, ["extendedAttrs"] = attrs };
                if (Attributes is not null) item["extendedAttrs"] = JsonNode.Parse(Attributes);
                if (SecondKeyword is not null) item["keyWord"] = SecondKeyword;
                Change?.Invoke(item);
                data = item;
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) {
                Content = new StringContent(new JsonObject { ["code"] = 0, ["data"] = data }.ToJsonString()) });
        }
    }
    private static void Check(bool condition, string message) { if (!condition) throw new Exception(message); }
    private static async Task Fails(Func<Task> work, string message)
    { try { await work(); } catch (HttpRequestException) { return; } throw new Exception(message); }
}
