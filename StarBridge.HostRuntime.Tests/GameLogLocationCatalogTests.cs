using StarBridge.Core.Locations;
using System.Text;
using StarBridge.HostRuntime.Presence;

internal static class GameLogLocationCatalogTests
{
    internal static bool HasPack => typeof(GameLogRuntime).Assembly
        .GetManifestResourceNames().Contains("StarBridge.LocationCatalog.json");

    internal static Task SyntheticAndAbsentCatalog()
    {
        const string json = """
            {"schemaVersion":1,"entries":[
              {"canonicalCode":"Synthetic_Test_Port","nameEn":"Test Port","nameZh":"测试港"}
            ]}
            """;
        using var input = new MemoryStream(Encoding.UTF8.GetBytes(json));
        var index = GameLogLocationNameIndex.Load(input);
        if (index.FindDisplay("Test Port") is not { ChineseName: "测试港" } || index.Find("Test Port") is not null)
            throw new Exception("Shared display names localize without broadening log identity parsing.");
        using var ambiguous = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,"entries":[
              {"canonicalCode":"A","nameEn":"Same Port","nameZh":"甲"},
              {"canonicalCode":"B","nameEn":"Same Port","nameZh":"乙"}
            ]}
            """));
        if (GameLogLocationNameIndex.Load(ambiguous).FindDisplay("Same Port") is not null)
            throw new Exception("Ambiguous display names must retain the original label.");
        if (index.Find("LOC_Synthetic_Test_Port [42]") is not { EnglishName: "Test Port", ChineseName: "测试港" })
            throw new Exception("Synthetic catalog must exercise real normalization and localization.");
        if (index.Find("Unmapped_Test_Port") is not null ||
            GameLogLocationNameIndex.Load(null).Find("Synthetic_Test_Port") is not null)
            throw new Exception("Missing entries or optional catalog must remain unknown.");
        using var invalid = new MemoryStream(Encoding.UTF8.GetBytes("{invalid"));
        if (GameLogLocationNameIndex.Load(invalid).Find("Synthetic_Test_Port") is not null)
            throw new Exception("Invalid catalog must not fabricate a location.");
        return Task.CompletedTask;
    }

    // User-confirmed 2026-11-26: Wikelo's Kinga station quantum target, under the game's Chinese name.
    internal static Task KingaQuantumTarget()
    {
        if (!HasPack) return Task.CompletedTask;
        var index = GameLogLocationNameIndex.Load();
        foreach (var code in new[] { "ab_collector_gas_Stanton4", "LOC_ab_collector_gas_Stanton4", "ab_collector_gas_Stanton4 [42]", "TheCollectorAsteroid_Stanton4" })
        {
            if (index.Find(code) is not { ChineseName: "维克洛百货 金伽空间站", EnglishName: "Wikelo Emporium Kinga Station" })
                throw new Exception("Kinga quantum target must show Wikelo's station: " + code);
        }
        if (index.FindCanonicalCode("ab_collector_gas_Stanton4") != "TheCollectorAsteroid_Stanton4")
            throw new Exception("Kinga quantum target must keep the station identity.");
        return Task.CompletedTask;
    }

    internal static Task SupplementAliases()
    {
        using var input = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,
             "entries":[{"canonicalCode":"Port","nameEn":"Port","nameZh":"港口"}],
             "aliases":[{"code":"LOC_Existing","canonicalCode":"Port","nameEn":"Existing Name"}]}
            """));
        LocationAliasSupplementEntry[] supplement =
        [
            new("existing", "Port", "A"),
            new("Missing", "UnknownPort", "B"),
            new("NewAlias", "Port", "C")
        ];
        var synthetic = GameLogLocationNameIndex.Load(input, null, supplement);
        if (synthetic.Find("existing") is not { EnglishName: "Existing Name" } ||
            synthetic.Find("Missing") is not null || synthetic.FindCanonicalCode("Missing") is not null ||
            synthetic.Find("LOC_NewAlias") is not { ChineseName: "港口", EnglishName: "Port" } ||
            synthetic.FindCanonicalCode("NewAlias") != "Port")
            throw new Exception("Host supplement synthetic catalog did not preserve precedence or target identity.");

        // R1: never shadow compatibility names, dynamic patterns or navigation routes, and only
        // target catalogue entries (not aliases, not earlier supplement rows).
        using var guarded = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,
             "dynamicPatterns":[{"pattern":"^Synthetic_\\d+$","nameEn":"Dynamic","nameZh":"动态"}],
             "entries":[{"canonicalCode":"Port","nameEn":"Port","nameZh":"港口"}],
             "aliases":[{"code":"Existing","canonicalCode":"Port"}]}
            """));
        using var compatibility = new MemoryStream(Encoding.UTF8.GetBytes("Old=旧称\n"));
        LocationAliasSupplementEntry[] shadowing =
        [
            new("Old", "Port", "B"),
            new("Synthetic_12", "Port", "B"),
            new("rs_ext_pyro3_l1", "Port", "B"),
            new("ToAlias", "Existing", "B"),
            new("First", "Port", "B"),
            new("Second", "First", "B")
        ];
        var shadowed = GameLogLocationNameIndex.Load(guarded, compatibility, shadowing);
        if (shadowed.Find("Old") is not { EnglishName: "Old", ChineseName: "旧称" } || shadowed.FindCanonicalCode("Old") is not null ||
            shadowed.Find("Synthetic_12 [3]") is not { EnglishName: "Dynamic", CanSynchronize: false } ||
            shadowed.FindCanonicalCode("Synthetic_12") is not null ||
            shadowed.FindCanonicalCode("rs_ext_pyro3_l1") == "Port" ||
            shadowed.FindCanonicalCode("ToAlias") is not null ||
            shadowed.FindCanonicalCode("First") != "Port" || shadowed.FindCanonicalCode("Second") is not null)
            throw new Exception("Host supplement must not shadow compatibility, dynamic or navigation codes, nor target aliases.");

        // R2: double-prefix inputs keep reaching compatibility names and dynamic patterns, and a
        // pattern that times out skips the row instead of failing the whole index.
        var longCode = new string('a', 200) + "!";
        using var doubled = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,
             "dynamicPatterns":[{"pattern":"^LOC_LOC_Y$","nameEn":"Dynamic","nameZh":"动态"},
                                {"pattern":"^(a+)+$","nameEn":"Slow","nameZh":"慢"}],
             "entries":[{"canonicalCode":"Port","nameEn":"Port","nameZh":"港口"}]}
            """));
        using var doubledCompatibility = new MemoryStream(Encoding.UTF8.GetBytes("LOC_LOC_X=旧称\n"));
        var twice = GameLogLocationNameIndex.Load(doubled, doubledCompatibility,
            [new("X", "Port", "B"), new("LOC_Y", "Port", "B"), new(longCode, "Port", "B"), new("Free", "Port", "B")]);
        if (twice.Find("LOC_LOC_X") is not { ChineseName: "旧称" } || twice.FindCanonicalCode("LOC_LOC_X") is not null ||
            twice.Find("LOC_LOC_Y [3]") is not { EnglishName: "Dynamic", CanSynchronize: false } ||
            twice.FindCanonicalCode("LOC_LOC_Y") is not null ||
            twice.FindCanonicalCode(longCode) is not null ||
            twice.Find("Port") is not { ChineseName: "港口" } ||
            twice.FindCanonicalCode("Free") != "Port" || twice.FindCanonicalCode("LOC_Free") != "Port")
            throw new Exception("Host supplement must not shadow double-prefix inputs, and a slow pattern must not drop the index.");

        // R3: a doubled-prefix row is never stored (its bare form would shadow X), and a custom
        // prefix still respects the navigation station map in its prefixed form.
        using var bare = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,
             "dynamicPatterns":[{"pattern":"^Z$","nameEn":"Dynamic","nameZh":"动态"}],
             "entries":[{"canonicalCode":"Port","nameEn":"Port","nameZh":"港口"}]}
            """));
        using var bareCompatibility = new MemoryStream(Encoding.UTF8.GetBytes("X=旧称\n"));
        var doubledRows = GameLogLocationNameIndex.Load(bare, bareCompatibility,
            [new("LOC_LOC_X", "Port", "B"), new("LOC_LOC_Z", "Port", "B")]);
        if (doubledRows.Find("X") is not { ChineseName: "旧称" } || doubledRows.FindCanonicalCode("X") is not null ||
            doubledRows.Find("Z [3]") is not { EnglishName: "Dynamic", CanSynchronize: false } ||
            doubledRows.FindCanonicalCode("Z") is not null)
            throw new Exception("Host supplement must drop doubled-prefix rows.");
        using var customPrefix = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,"normalization":{"optionalQuantumPrefix":"rs_ext_"},
             "entries":[{"canonicalCode":"Port","nameEn":"Port","nameZh":"港口"}]}
            """));
        var custom = GameLogLocationNameIndex.Load(customPrefix, null, [new("pyro3_l1", "Port", "B")]);
        if (custom.FindCanonicalCode("rs_ext_pyro3_l1") == "Port" || custom.FindCanonicalCode("pyro3_l1") == "Port")
            throw new Exception("Host supplement must respect navigation routes under a custom prefix.");

        var absent = GameLogLocationNameIndex.Load(null, null, supplement);
        if (absent.HasCanonicalLocations || supplement.Any(alias => absent.Find(alias.Code) is not null))
            throw new Exception("Host supplement must remain inactive without a catalog.");

        if (!HasPack)
        {
            Console.WriteLine("SKIP Host supplement display names (embedded location pack absent, 58 rows)");
            return Task.CompletedTask;
        }

        var index = GameLogLocationNameIndex.Load();
        var failures = new List<string>();
        var hasLegacy = typeof(GameLogRuntime).Assembly.GetManifestResourceNames()
            .Contains("StarBridge.LocationCompatibilityNames.txt");
        foreach (var (code, canonical, expectedZh, en) in SupplementExpected)
        {
            // Builds with the legacy list show its name for the Nyx gateway, same as Desktop.
            var zh = hasLegacy && canonical == "RR_JP_NyxCastra" ? "斯坦顿星门(尼克斯)" : expectedZh;
            var alternate = code.StartsWith("LOC_", StringComparison.OrdinalIgnoreCase) ? code[4..] : "LOC_" + code;
            foreach (var variant in new[] { code, alternate })
            {
                var actual = index.Find(variant);
                var actualCanonical = index.FindCanonicalCode(variant);
                if (actual?.ChineseName != zh || actual?.EnglishName != en || actualCanonical != canonical)
                    failures.Add($"{variant}: expected ({canonical}, {zh}, {en}); got ({actualCanonical}, {actual?.ChineseName}, {actual?.EnglishName})");
            }
        }

        if (failures.Count > 0)
            throw new Exception(string.Join(Environment.NewLine, failures));

        Console.WriteLine($"PASS Host supplement display names ({SupplementExpected.Length} rows, both prefixes)");
        return Task.CompletedTask;
    }

    // batch121 regression: an alias of a navigation station (here RR_ARC_L1) must show the
    // station's full name even when the legacy compatibility list carries a short label.
    internal static Task StationAliasesWithCompatibilityNames()
    {
        using var input = new MemoryStream(Encoding.UTF8.GetBytes("""
            {"schemaVersion":1,
             "entries":[{"canonicalCode":"RR_ARC_L1","nameEn":"Catalog","nameZh":"目录名"}]}
            """));
        using var legacy = new MemoryStream(Encoding.UTF8.GetBytes("RR_ARC_L1=弧 ARC L1\n"));
        var synthetic = GameLogLocationNameIndex.Load(input, legacy, [new("Synthetic_ARC_Alias", "RR_ARC_L1", "B")]);
        var station = synthetic.Find("RR_ARC_L1");
        var alias = synthetic.Find("LOC_Synthetic_ARC_Alias");
        if (station is null || station.ChineseName == "弧 ARC L1" ||
            alias?.ChineseName != station.ChineseName || alias?.EnglishName != station.EnglishName)
            throw new Exception($"Navigation station alias must follow the station name; got ({alias?.ChineseName}) vs ({station?.ChineseName}).");

        var hasLegacy = typeof(GameLogRuntime).Assembly.GetManifestResourceNames()
            .Contains("StarBridge.LocationCompatibilityNames.txt");
        if (!HasPack || !hasLegacy)
        {
            Console.WriteLine("SKIP Host Stanton relay names with legacy list (pack or legacy list not embedded)");
            return Task.CompletedTask;
        }
        var index = GameLogLocationNameIndex.Load();
        var failures = new List<string>();
        foreach (var (code, zh, en) in StantonRelayExpected)
        {
            var actual = index.Find(code);
            if (actual?.ChineseName != zh || actual?.EnglishName != en)
                failures.Add($"{code}: expected ({zh}, {en}); got ({actual?.ChineseName}, {actual?.EnglishName})");
        }
        if (failures.Count > 0)
            throw new Exception(string.Join(Environment.NewLine, failures));
        Console.WriteLine($"PASS Host Stanton relay names with legacy list ({StantonRelayExpected.Length} codes)");
        return Task.CompletedTask;
    }

    // D330: the 17 Stanton relay stations and the 15 unpacked aliases that point at them.
    private static readonly (string Code, string Zh, string En)[] StantonRelayExpected =
    [
        ("RR_HUR_L1", "赫-L1 绿色林地站", "HUR-L1 Green Glade Station"),
        ("LOC_RR_S1_L1", "赫-L1 绿色林地站", "HUR-L1 Green Glade Station"),
        ("RR_S1_L1", "赫-L1 绿色林地站", "HUR-L1 Green Glade Station"),
        ("RR_HUR_L2", "赫-L2 坚贞梦想站", "HUR-L2 Faithful Dream Station"),
        ("LOC_RR_S1_L2", "赫-L2 坚贞梦想站", "HUR-L2 Faithful Dream Station"),
        ("RR_S1_L2", "赫-L2 坚贞梦想站", "HUR-L2 Faithful Dream Station"),
        ("RR_HUR_L3", "赫-L3 雷霆快车站", "HUR-L3 Thundering Express Station"),
        ("LOC_RR_S1_L3", "赫-L3 雷霆快车站", "HUR-L3 Thundering Express Station"),
        ("RR_S1_L3", "赫-L3 雷霆快车站", "HUR-L3 Thundering Express Station"),
        ("RR_HUR_L4", "赫-L4 旋律领域站", "HUR-L4 Melodic Fields Station"),
        ("LOC_RR_S1_L4", "赫-L4 旋律领域站", "HUR-L4 Melodic Fields Station"),
        ("RR_S1_L4", "赫-L4 旋律领域站", "HUR-L4 Melodic Fields Station"),
        ("RR_HUR_L5", "赫-L5 高速路线站", "HUR-L5 High Course Station"),
        ("LOC_RR_S1_L5", "赫-L5 高速路线站", "HUR-L5 High Course Station"),
        ("RR_S1_L5", "赫-L5 高速路线站", "HUR-L5 High Course Station"),
        ("RR_CRU_L1", "十-L1 雄心伟梦站", "CRU-L1 Ambitious Dream Station"),
        ("LOC_RR_S2_L1", "十-L1 雄心伟梦站", "CRU-L1 Ambitious Dream Station"),
        ("RR_S2_L1", "十-L1 雄心伟梦站", "CRU-L1 Ambitious Dream Station"),
        ("RR_CRU_L4", "十-L4 轻浅田野站", "CRU-L4 Shallow Fields Station"),
        ("LOC_RR_S2_L4", "十-L4 轻浅田野站", "CRU-L4 Shallow Fields Station"),
        ("RR_S2_L4", "十-L4 轻浅田野站", "CRU-L4 Shallow Fields Station"),
        ("RR_CRU_L5", "十-L5 美丽峡谷站", "CRU-L5 Beautiful Glen Station"),
        ("LOC_RR_S2_L5", "十-L5 美丽峡谷站", "CRU-L5 Beautiful Glen Station"),
        ("RR_S2_L5", "十-L5 美丽峡谷站", "CRU-L5 Beautiful Glen Station"),
        ("RR_ARC_L1", "弧-L1 广袤森林站", "ARC-L1 Wide Forest Station"),
        ("LOC_RR_S3_L1", "弧-L1 广袤森林站", "ARC-L1 Wide Forest Station"),
        ("RR_S3_L1", "弧-L1 广袤森林站", "ARC-L1 Wide Forest Station"),
        ("RR_ARC_L2", "弧-L2 活力小径站", "ARC-L2 Lively Pathway Station"),
        ("RR_ARC_L3", "弧-L3 摩登快车站", "ARC-L3 Modern Express Station"),
        ("LOC_RR_S3_L3", "弧-L3 摩登快车站", "ARC-L3 Modern Express Station"),
        ("RR_S3_L3", "弧-L3 摩登快车站", "ARC-L3 Modern Express Station"),
        ("RR_ARC_L4", "弧-L4 黯淡幽谷站", "ARC-L4 Faint Glen Station"),
        ("RR_ARC_L5", "弧-L5 黄色核心站", "ARC-L5 Yellow Core Station"),
        ("LOC_RR_S3_L5", "弧-L5 黄色核心站", "ARC-L5 Yellow Core Station"),
        ("RR_S3_L5", "弧-L5 黄色核心站", "ARC-L5 Yellow Core Station"),
        ("RR_MIC_L1", "微-L1 浅边站", "MIC-L1 Shallow Frontier Station"),
        ("LOC_RR_S4_L1", "微-L1 浅边站", "MIC-L1 Shallow Frontier Station"),
        ("RR_S4_L1", "微-L1 浅边站", "MIC-L1 Shallow Frontier Station"),
        ("RR_MIC_L2", "微-L2 长林站", "MIC-L2 Long Forest Station"),
        ("LOC_RR_S4_L2", "微-L2 长林站", "MIC-L2 Long Forest Station"),
        ("RR_S4_L2", "微-L2 长林站", "MIC-L2 Long Forest Station"),
        ("RR_MIC_L3", "微-L3 无尽漫游站", "MIC-L3 Endless Odyssey Station"),
        ("LOC_RR_S4_L3", "微-L3 无尽漫游站", "MIC-L3 Endless Odyssey Station"),
        ("RR_S4_L3", "微-L3 无尽漫游站", "MIC-L3 Endless Odyssey Station"),
        ("RR_MIC_L4", "微-L4 红色十字路口站", "MIC-L4 Red Crossroads Station"),
        ("LOC_RR_S4_L4", "微-L4 红色十字路口站", "MIC-L4 Red Crossroads Station"),
        ("RR_S4_L4", "微-L4 红色十字路口站", "MIC-L4 Red Crossroads Station"),
        ("RR_MIC_L5", "微-L5 现代伊卡洛斯站", "MIC-L5 Modern Icarus Station"),
    ];

    // Fixed display expectations from expected-names.tsv.
    private static readonly (string Code, string Canonical, string Zh, string En)[] SupplementExpected =
    [
        ("ab_mine_pyro_regiona_med_013", "AsteroidCluster_MiningBase_Pyro_RegionA_Medium_13", "派罗小行星采矿基地 RMB-GREX", "RMB-GREX"),
        ("ab_mine_pyro_regiona_med_016", "AsteroidCluster_MiningBase_Pyro_RegionA_Medium_16", "派罗小行星采矿基地 RMB-LAZO", "RMB-LAZO"),
        ("ab_mine_pyro_regionb_med_001", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_01", "派罗小行星采矿基地 RMB-LEST", "RMB-LEST"),
        ("ab_mine_pyro_regionb_med_002", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_02", "派罗小行星采矿基地 RMB-JONG", "RMB-JONG"),
        ("ab_mine_pyro_regionb_med_003", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_03", "派罗小行星采矿基地 RMB-KNAP", "RMB-KNAP"),
        ("ab_mine_pyro_regionb_med_004", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_04", "派罗小行星采矿基地 RMB-OXID", "RMB-OXID"),
        ("ab_mine_pyro_regionb_med_005", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_05", "派罗小行星采矿基地 RMB-PALL", "RMB-PALL"),
        ("ab_mine_pyro_regionb_med_010", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_10", "派罗小行星采矿基地 RMB-GRAY", "RMB-GRAY"),
        ("ab_mine_pyro_regionb_med_014", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_14", "派罗小行星采矿基地 RMB-HORN", "RMB-HORN"),
        ("ab_mine_pyro_regionb_med_015", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_15", "派罗小行星采矿基地 RMB-KIFF", "RMB-KIFF"),
        ("ab_mine_pyro_regionb_med_017", "AsteroidCluster_MiningBase_Pyro_RegionB_Medium_17", "派罗小行星采矿基地 RMB-PEKE", "RMB-PEKE"),
        ("ab_mine_pyro_regionb_sml_002", "AsteroidCluster_MiningBase_Pyro_RegionB_Small_02", "派罗小行星采矿基地 RMB-AXIL", "RMB-AXIL"),
        ("ab_mine_pyro_regionb_sml_004", "AsteroidCluster_MiningBase_Pyro_RegionB_Small_04", "派罗小行星采矿基地 RMB-YEAD", "RMB-YEAD"),
        ("ab_mine_pyro_regiond_med_003", "AsteroidCluster_MiningBase_Pyro_RegionD_Medium_03", "派罗小行星采矿基地 RMB-SOWL", "RMB-SOWL"),
        ("ab_mine_stanton1_med_003", "AsteroidCluster_MiningBase_Stanton1_Medium_03", "采矿基地 #LBP-UN5", "Mining Base #LBP-UN5"),
        ("ab_mine_stanton1_med_008", "AsteroidCluster_MiningBase_Stanton1_Medium_08", "采矿基地 #ODD-E9B", "Mining Base #ODD-E9B"),
        ("ab_mine_stanton1_sml_003", "AsteroidCluster_MiningBase_Stanton1_Small_03", "采矿基地 #R08-Y3K", "Mining Base #R08-Y3K"),
        ("ab_mine_stanton2_med_001", "AsteroidCluster_MiningBase_Stanton2_Medium_01", "采矿基地 #UU6-1EI", "Mining Base #UU6-1EI"),
        ("ab_mine_stanton3_med_009", "AsteroidCluster_MiningBase_Stanton3_Medium_09", "采矿基地 #BRE-582", "Mining Base #BRE-582"),
        ("ab_mine_stanton4_med_002", "AsteroidCluster_MiningBase_Stanton4_Medium_02", "采矿基地 #GO4-CH0", "Mining Base #GO4-CH0"),
        ("ab_mine_stanton4_med_003", "AsteroidCluster_MiningBase_Stanton4_Medium_03", "采矿基地 #AL5-XPD", "Mining Base #AL5-XPD"),
        ("ab_pyro_final_set_dungeon_executive-001", "AsteroidClusterBase_Pyro_Dungeon_Executive_001", "焰联-行政机库-0-1", "PYAM-EXHANG-0-1"),
        ("Area18_City_objectContainer", "Stanton3_Area18", "18区", "Area18"),
        ("glaciemring_TransitPoint_Alpha", "TransitPoint_Glaciem_Alpha", "冰川中转点 Alpha", "Transit Point Glaciem Alpha"),
        ("glaciemring_TransitPoint_Bravo", "TransitPoint_Glaciem_Bravo", "冰川中转点 Bravo", "Transit Point Glaciem Bravo"),
        ("GrimHEX_OC", "GrimHEX", "六角湾", "Grim HEX"),
        ("LOC_RR_S1_L1", "RR_HUR_L1", "赫-L1 绿色林地站", "HUR-L1 Green Glade Station"),
        ("LOC_RR_S1_L2", "RR_HUR_L2", "赫-L2 坚贞梦想站", "HUR-L2 Faithful Dream Station"),
        ("LOC_RR_S1_L3", "RR_HUR_L3", "赫-L3 雷霆快车站", "HUR-L3 Thundering Express Station"),
        ("LOC_RR_S1_L4", "RR_HUR_L4", "赫-L4 旋律领域站", "HUR-L4 Melodic Fields Station"),
        ("LOC_RR_S1_L5", "RR_HUR_L5", "赫-L5 高速路线站", "HUR-L5 High Course Station"),
        ("LOC_RR_S2_L1", "RR_CRU_L1", "十-L1 雄心伟梦站", "CRU-L1 Ambitious Dream Station"),
        ("LOC_RR_S2_L4", "RR_CRU_L4", "十-L4 轻浅田野站", "CRU-L4 Shallow Fields Station"),
        ("LOC_RR_S2_L5", "RR_CRU_L5", "十-L5 美丽峡谷站", "CRU-L5 Beautiful Glen Station"),
        ("LOC_RR_S3_L1", "RR_ARC_L1", "弧-L1 广袤森林站", "ARC-L1 Wide Forest Station"),
        ("LOC_RR_S3_L3", "RR_ARC_L3", "弧-L3 摩登快车站", "ARC-L3 Modern Express Station"),
        ("LOC_RR_S3_L5", "RR_ARC_L5", "弧-L5 黄色核心站", "ARC-L5 Yellow Core Station"),
        ("LOC_RR_S4_L1", "RR_MIC_L1", "微-L1 浅边站", "MIC-L1 Shallow Frontier Station"),
        ("LOC_RR_S4_L2", "RR_MIC_L2", "微-L2 长林站", "MIC-L2 Long Forest Station"),
        ("LOC_RR_S4_L3", "RR_MIC_L3", "微-L3 无尽漫游站", "MIC-L3 Endless Odyssey Station"),
        ("LOC_RR_S4_L4", "RR_MIC_L4", "微-L4 红色十字路口站", "MIC-L4 Red Crossroads Station"),
        ("ObjectContainer_Lorville_City", "Stanton1_Lorville", "罗威尔", "Lorville"),
        ("OOC_Stanton2_L3", "Stanton2_L3", "十 CRU L3", "CRU L3"),
        ("Orison_LOC", "Stanton2_Orison", "奥里森", "Orison"),
        ("RegionA_1base_ab_pyro_final_set_encounter-001", "AsteroidCluster_1Base_Pyro_Encounter_RegionA_001", "远星站-阿尔法", "RAB-ALPHA"),
        ("RegionA_1base_ab_pyro_final_set_encounter-002", "AsteroidCluster_1Base_Pyro_Encounter_RegionA_002", "远星站-桐树", "RAB-TUNG"),
        ("RegionA_3base_ab_pyro_final_set_encounter-001", "AsteroidCluster_3Bases_Pyro_Encounter_RegionA_001", "远星站-点火", "RAB-IGNITION"),
        ("RegionB_1base_ab_pyro_final_set_encounter-001", "AsteroidCluster_1Base_Pyro_Encounter_RegionB_001", "远星站-威士忌", "RAB-WHISKEY"),
        ("RegionB_1base_ab_pyro_final_set_encounter-002", "AsteroidCluster_1Base_Pyro_Encounter_RegionB_002", "远星站-查理", "RAB-CHARLIE"),
        ("RegionB_1base_ab_pyro_final_set_encounter-003", "AsteroidCluster_1Base_Pyro_Encounter_RegionB_003", "远星站-约克", "RAB-YORK"),
        ("RegionC_3base_ab_pyro_final_set_encounter-001", "AsteroidCluster_3Bases_Pyro_Encounter_RegionC_001", "远星站-异种", "RAB-XENO"),
        // D326 (11-27): former tier D rows; P1_L4 and P3_L2 point at the Pyro Lagrange points.
        ("P1_L3", "RR_P1_L3", "焰联-远程站-1-3", "PYAM-FARSTAT-1-3"),
        ("P2_L3", "RR_P2_L3", "焰联-远程站-2-3", "PYAM-FARSTAT-2-3"),
        ("P5_L3", "RR_P5_L3", "焰联-远程站-5-3", "PYAM-FARSTAT-5-3"),
        ("levski_all-001", "Nyx_Levski", "列夫斯基", "Levski"),
        ("rs_ext_nyx-castra_jp1", "RR_JP_NyxCastra", "尼克斯恒星 / 斯坦顿星门（RR_JP_NyxCastra）", "Stanton Gateway"),
        ("P1_L4", "Pyro1_L4", "派1 L4", "PYR1 L4"),
        ("P3_L2", "Pyro3_L2", "派3 L2", "PYR3 L2"),
    ];
}
