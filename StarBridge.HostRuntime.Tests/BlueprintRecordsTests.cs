using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class BlueprintRecordsTests
{
    private static readonly BridgeAccountContext Owner = new("test", "synthetic", "blueprint-owner");
    private static readonly DateTimeOffset At = new(2025, 1, 1, 0, 0, 0, TimeSpan.Zero);
    private const string Handle = "Synthetic_A";
    private const string Name = "Synthetic Blueprint A";
    private static string Identity => $"<{At:O}> nickname=\"{Handle}\" playerGEID=0000";
    private static string Line => $"<{At:O}> [Notice] <SHUDEvent_OnNotification> Added notification " +
        $"\"Received Blueprint: {Name}\" [0000] to queue. MissionId: [{Guid.Empty}] ObjectiveId: [0000]";
    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
    }

    internal static async Task Run()
    {
        ParseAndObserve();
        NameBoundaries();
        var root = Directory.CreateTempSubdirectory("sb-blueprints-").FullName;
        try
        {
            await LocalizedArchiveAndLive(Path.Combine(root, "localized"), LocalizedNotifications());
            await NameWhitelistAcrossEntrypoints(Path.Combine(root, "identity"));
            await AmbiguousTranslationsAcrossBatches(Path.Combine(root, "ambiguity"));
            await PartialActiveTrailer(Path.Combine(root, "partial"));
            AdjacentLocalizedNames(Path.Combine(root, "adjacent"));
            await LocalizedKeyUpgrade(Path.Combine(root, "upgrade"));
            await Storage(root);
            await ReusedNotificationAndLegacySnapshot(Path.Combine(root, "legacy"));
            await Import(root);
            Installer();
        }
        finally { Directory.Delete(root, true); }
    }

    private static void ParseAndObserve()
    {
        var receipt = BlueprintReceipt.Parse(Line, At);
        Check(receipt is { Name: Name, NotificationId: "0000", ObjectiveId: "0000" } &&
            receipt.MissionId == Guid.Empty.ToString(), "optional fields");
        var loose = Line.Split(" [0000]")[0].Replace(Name, "合成 / A-1 + (#)")
            .Replace("Received Blueprint:", "rEcEiVeD   bLuEpRiNt  :  ").Replace("Added notification", "ADDED   notification") + " to   queue";
        Check(BlueprintReceipt.Parse(loose, At) is { Name: "合成 / A-1 + (#)", MissionId: null, NotificationId: null },
            "loose HUD and safe punctuation");
        Check(BlueprintReceipt.Parse(Line.Replace("[0000] to", "[] to"), At) is { NotificationId: null },
            "empty notification ID");
        foreach (var action in new[] { "Showing", "Fading", "Removed" })
            Check(BlueprintReceipt.Parse(Line.Replace("Added", action), At) is null, "only enqueue");
        Check(BlueprintReceipt.Parse(Line.Replace("Received Blueprint:", "<EM4>[蓝图]</EM4>"), At) is null, "marker ignored");
        Check(BlueprintReceipt.Parse(Line.Replace("\" [0000]", " [0000]"), At) is null, "closing quote required");

        var tracker = new GameLogSessionTracker();
        var seen = new List<BlueprintReceipt>();
        tracker.BlueprintReceived += (handle, row) => { Check(handle == Handle, "local identity"); seen.Add(row); };
        tracker.Observe(Line, live: true, stamp: At);
        tracker.Observe(Identity, stamp: At);
        tracker.Observe(Line, live: true, stamp: At);
        tracker.Observe($"<{At:O}> <Join PU> shard[pub_synthetic_0000]", stamp: At);
        tracker.Observe(Line, live: false, stamp: At);
        tracker.Observe(Line, live: true, stamp: At);
        Check(seen.Count == 1, "only live, connected, identified");
    }

    private const string Display = "合成样品（甲） / 乙-2.0";
    private static string Header => $"<{At:O}> [Notice] <SHUDEvent_OnNotification> Added notification \"已收到蓝图：{Display}";
    private static string Tail => $"<{At:O}> {Name}: \" [0000] to queue. New queue size: 1, MissionId: [{Guid.Empty}], ObjectiveId: []";

    private static BlueprintReceipt LocalizedNotifications()
    {
        var tracker = new GameLogSessionTracker();
        var seen = new List<BlueprintReceipt>();
        tracker.BlueprintReceived += (_, receipt) => seen.Add(receipt);
        tracker.Observe(Identity, stamp: At);
        tracker.Observe($"<{At:O}> <Join PU> shard[pub_synthetic_0000]", stamp: At);
        void Live(string line, DateTimeOffset? stamp = null) => tracker.Observe(line, live: true, stamp: stamp ?? At);
        Live(Header);
        Live(Tail, At.AddMilliseconds(10));
        Check(seen.Single() is { Name: Display, NameEn: Name, NotificationId: "0000" } && seen[0].At == At,
            "localized item keeps header timestamp");
        Live(Header.Replace(Display, "合成组件 Synthetic (S1)"));
        Live(Tail.Replace(Name, "[流速氢… | 血量…]"));
        Check(seen[1] is { Name: "合成组件 Synthetic (S1)", NameEn: null }, "attributes excluded");
        Live(Header.Replace("蓝图：", "藍圖:"));
        Live(Tail);
        Check(seen[2] is { Name: Display, NameEn: Name }, "traditional half-width");
        Live($"<{At:O}>    \"已收到蓝图：{Display}");
        Live(Tail);
        Live(Header);
        Live("intervening");
        Live(Tail);
        Live(Header);
        Live(Tail, At.AddSeconds(3));
        Live(Header);
        Live(Tail, At.AddSeconds(-1));
        Live(Header);
        tracker.Observe(Tail, live: false, stamp: At);
        Live(Tail);
        foreach (var bad in new[] { "Player=X", "C:/Synthetic", "a\tb", new string('A', 121) })
        {
            Live(Header.Replace(Display, bad));
            Live(Tail);
            Live(Header);
            Live(Tail.Replace(Name, bad));
        }
        Live(Header);
        tracker.Reset();
        Check(!tracker.AwaitingBlueprint && seen.Count == 8 && seen.Skip(3).All(r => r is { Name: Display, NameEn: null }),
            "unsafe or interrupted successor retains only the safe display name");
        return seen[0];
    }

    private static async Task LocalizedArchiveAndLive(string root, BlueprintReceipt liveReceipt)
    {
        var live = Directory.CreateDirectory(Path.Combine(root, "LIVE")).FullName;
        var path = Path.Combine(live, "Game.log");
        var backups = Directory.CreateDirectory(Path.Combine(live, "logbackups")).FullName;
        File.WriteAllLines(path, [Identity, Header, Tail, Header, Tail, Header, "", Tail, Header]);
        File.WriteAllLines(Path.Combine(backups, "a.log"), [Tail, Identity,
            Header.Replace("蓝图：", "藍圖:").Replace(Display, "合成異譯"), Tail.Replace(Name, "synthetic  blueprint a"),
            Header.Replace(Display, "合成组件 Synthetic"), Tail.Replace(Name, "[护盾 S1 工业 B]"), Header]);
        var scan = GameplayHistoryScanner.ScanBlueprints(path, Handle);
        Check(scan.FilesScanned == 2 && scan.Records.Length == 5 && scan.Records[2].NameEn == null, "blank interrupts pairing");
        await using var store = new LocalBlueprintRecords(root);
        store.Observe(Owner, [liveReceipt], () => true);
        await store.FlushAsync();
        Check(await store.MergeAsync(Owner, scan.Records, () => true) == (2, 3), "live/import and translation dedup");
        Check(await store.MergeAsync(Owner, [BlueprintReceipt.Parse(Line, At)!], () => true) == (0, 1),
            "English and localized share fingerprint");
        var snapshot = await store.ReadAsync(Owner);
        Check(snapshot.Records.Length == 2 && snapshot.Records.Single(r => r.Name == Display) is
            { NameEn: Name, Count: 2, Source: "live" } &&
            snapshot.Records.Single(r => r.NameEn == null).Key == "合成组件 SYNTHETIC", "snapshot keys");
        var request = BridgeEnvelope.Request("blueprintRecords.read", Guid.NewGuid().ToString("N"), 1,
            new { schemaVersion = 1 }, Owner);
        var records = BlueprintPage.Read(request, snapshot, null).Response.Payload.GetProperty("records");
        Check(records.EnumerateArray().Single(r => r.GetProperty("name").GetString() == Display)
            .GetProperty("nameEn").GetString() == Name, "bridge optional nameEn");
    }

    private static readonly string[] IdentityNames =
    [
        "A PlayerName: X", "A AccountId: 123456", "A PlayerHandle: X", "A PlayerName : X", "Ｐｌａｙｅｒ：X",
        "玩家：X", "账号：X", "Pl\u0430yer", "Pl\u03B1yer", "A /Users/x", "A /home/x", "~/x", "file:///x",
        "A //host/share", "Game.LoG", "A\u0001B", "A\tB", "A\u200BB", "A\u2028B", "A\u2029B",
        "Foo: Bar", "A＝B", "A：B", "A=B", "A，B", "A!", "A／／B", "A (/Users/X/Docs)", "A-/home/X/Docs", "A /User Data/X/Docs", "（／Users／X）", new string('名', 121)
    ];
    private static readonly string[] AllowedNames =
    [
        "Idris-P", "Named Edition", "A/B", "A/ B", "A /B", "Pembroke 'Rime'", "Valkyrie Identity",
        "合成护盾（甲）-2", "Pilot’s A-1 (Mk. II) · C & D + #", "ＡＢＣ", "Alpha Ω", new string('名', 120)
    ];

    private static async Task NameWhitelistAcrossEntrypoints(string root)
    {
        var live = Directory.CreateDirectory(Path.Combine(root, "LIVE")).FullName;
        var path = Path.Combine(live, "Game.log");
        var lines = new List<string> { Identity, $"<{At:O}> <Join PU> shard[pub_synthetic_0000]" };
        foreach (var bad in IdentityNames)
        {
            lines.AddRange([Line.Replace(Name, bad), Header.Replace(Display, bad), Tail,
                Header.Replace("蓝图", "藍圖").Replace(Display, bad), Tail, Header, Tail.Replace(Name, bad)]);
        }
        lines.AddRange(AllowedNames.Select(n => Line.Replace(Name, n)));
        lines.AddRange([Header.Replace(Display, "  合成   护盾  "), Tail.Replace(Name, "  Shield   A  "), Line]);
        var tracker = new GameLogSessionTracker();
        var seen = new List<BlueprintReceipt>();
        tracker.BlueprintReceived += (_, receipt) => seen.Add(receipt);
        foreach (var line in lines) tracker.Observe(line, live: true, stamp: At);
        void Verify(BlueprintReceipt[] receipts)
        {
            Check(receipts.Length == IdentityNames.Length + AllowedNames.Length + 2 &&
                receipts.Take(IdentityNames.Length).All(r => r is { Name: Display, NameEn: null, NotificationId: "0000" }) &&
                receipts.Skip(IdentityNames.Length).Take(AllowedNames.Length).Select(r => r.Name).SequenceEqual(AllowedNames) &&
                receipts[^2] is { Name: "合成 护盾", NameEn: "Shield A" } && receipts[^1].Name == Name,
                "invalid names skipped, invalid trailers lose only nameEn, valid siblings retained");
        }
        Verify(seen.ToArray());
        File.WriteAllLines(path, lines);
        Verify(GameplayHistoryScanner.ScanBlueprints(path, Handle).Records);

        await using var store = new LocalBlueprintRecords(root);
        var file = Path.Combine(Directory.CreateDirectory(store.DirectoryFor(Owner)).FullName, LocalBlueprintRecords.FileName);
        var samples = IdentityNames.Select(n => (Name: n, English: (string?)null))
            .Concat(IdentityNames.Select(n => (Name: Display, English: (string?)n)))
            .Concat(AllowedNames.Append("  合成   护盾  ").Append(Name).Select(n => (Name: n, English: (string?)null)))
            .ToArray();
        var snapshot = new BlueprintSnapshot(samples.Select(r => new BlueprintRow(BlueprintReceipt.Normalize(r.English ?? r.Name),
            r.Name, At, At, 1, "live", null, null, null, r.English)).ToArray(), true,
            samples.Select((r, i) => new BlueprintReceipt(r.Name, At, i.ToString(), null, null, null)
                .Fingerprint(BlueprintReceipt.Normalize(r.English ?? r.Name))).ToHashSet());
        File.WriteAllBytes(file, JsonSerializer.SerializeToUtf8Bytes(snapshot, BridgeProtocol.JsonOptions));
        var clean = await store.ReadAsync(Owner);
        Check(clean.DroppedRows == IdentityNames.Length * 2 &&
            clean.Records.Select(r => r.Name).ToHashSet().SetEquals(AllowedNames.Append("合成 护盾").Append(Name)),
            "snapshot rejects unsafe keys and keeps later siblings");
    }

    private static async Task AmbiguousTranslationsAcrossBatches(string root)
    {
        var old = new BlueprintReceipt("合成护盾", At, "100", "old", null, null);
        var alpha = old with { NameEn = "Shield Alpha", NotificationId = "101", At = At.AddSeconds(1), MissionId = "alpha" };
        var beta = old with { NameEn = "Shield Beta", NotificationId = "102", At = At.AddSeconds(2), MissionId = "beta" };
        BlueprintReceipt[][][] scenarios =
        [
            [[old, alpha, beta]], [[beta, alpha, old]], [[old], [beta, alpha]], [[old], [alpha], [beta]],
            [[beta], [old], [alpha]], [[alpha, beta], [old]], [[old, alpha], [beta]]
        ];
        BlueprintRow[] expected = [
            new("SHIELD BETA", old.Name, beta.At, beta.At, 1, "import", "beta", null, null, beta.NameEn),
            new("SHIELD ALPHA", old.Name, alpha.At, alpha.At, 1, "import", "alpha", null, null, alpha.NameEn),
            new(old.Name, old.Name, At, At, 1, "import", "old", null, null)
        ];
        for (var i = 0; i < scenarios.Length; i++)
        {
            var dir = Path.Combine(root, i.ToString());
            await using (var store = new LocalBlueprintRecords(dir))
            {
                foreach (var batch in scenarios[i])
                {
                    await store.MergeAsync(Owner, batch, () => true);
                    var current = await store.ReadAsync(Owner);
                    if (i == 3 && batch.Single() == alpha)
                        Check(current.Records.Single() is { Count: 2, NameEn: "Shield Alpha" }, "first unique promotion");
                }
            }
            await using var reopened = new LocalBlueprintRecords(dir);
            var before = await reopened.ReadAsync(Owner);
            Check(before.Records.SequenceEqual(expected) && before.Seen.Contains(old.Fingerprint(old.Name)),
                "ambiguous translations preserve original ownership");
            Check(await reopened.MergeAsync(Owner, [beta, old, alpha], () => true) == (0, 3), "restart replay");
            var after = await reopened.ReadAsync(Owner);
            Check(after.Records.SequenceEqual(expected) && before.Seen.SetEquals(after.Seen), "replay stable");
        }
        await using var overlap = new LocalBlueprintRecords(Path.Combine(root, "overlap"));
        var sameId = alpha with { NotificationId = old.NotificationId };
        await overlap.MergeAsync(Owner, [old], () => true, import: false);
        await overlap.MergeAsync(Owner, [sameId], () => true);
        Check((await overlap.ReadAsync(Owner)).Records.Single() is { Count: 1, Source: "live" }, "unique overlap keeps first source");
        await overlap.MergeAsync(Owner, [beta], () => true);
        expected[2] = expected[2] with { Source = "live" };
        Check((await overlap.ReadAsync(Owner)).Records.SequenceEqual(expected), "ambiguity undoes prior conversion");
    }

    private static async Task PartialActiveTrailer(string root)
    {
        var live = Directory.CreateDirectory(Path.Combine(root, "LIVE")).FullName;
        var path = Path.Combine(live, "Game.log");
        var split = Tail.IndexOf(" to queue", StringComparison.Ordinal);
        File.WriteAllText(path, Identity + "\r\n" + Header + "\r\n" + Tail[..split]);
        var partial = GameplayHistoryScanner.ScanBlueprints(path, Handle);
        Check(partial.FilesSkipped == 0 && partial.Records.Length == 0, "no partial active receipt");
        await using (var store = new LocalBlueprintRecords(root))
        {
            await store.MergeAsync(Owner, partial.Records, () => true);
            var tracker = new GameLogSessionTracker();
            tracker.Observe(Identity, stamp: At);
            tracker.Observe($"<{At:O}> <Join PU> shard[pub_synthetic_0000]", stamp: At);
            tracker.BlueprintReceived += (_, r) => store.Observe(Owner, [r], () => true);
            tracker.Observe(Header, live: true, stamp: At);
            File.AppendAllText(path, Tail[split..] + "\r\n");
            tracker.Observe(Tail, live: true, stamp: At);
            await store.FlushAsync();
            var completed = GameplayHistoryScanner.ScanBlueprints(path, Handle).Records;
            Check(completed.Single() is { NotificationId: "0000", NameEn: Name } &&
                await store.MergeAsync(Owner, completed, () => true) == (0, 1), "live and scan agree");
        }
        await using var reopened = new LocalBlueprintRecords(root);
        var snapshot = await reopened.ReadAsync(Owner);
        Check(snapshot.Records.Single() is { Count: 1, Source: "live" } &&
            snapshot.Seen.SetEquals([BlueprintReceipt.Parse(Line, At)!.Fingerprint(BlueprintReceipt.Normalize(Name))]),
            "single notification fingerprint after restart");
        var archive = Directory.CreateDirectory(Path.Combine(live, "logbackups")).FullName;
        File.WriteAllText(Path.Combine(archive, "a.log"), Identity + "\n" + Line);
        Check(GameplayHistoryScanner.ScanBlueprints(path, Handle).Records.Length == 2, "archive retains final line");
    }

    private static void AdjacentLocalizedNames(string root)
    {
        var path = Path.Combine(Directory.CreateDirectory(Path.Combine(root, "LIVE")).FullName, "Game.log");
        var traditional = Header.Replace("蓝图", "藍圖");
        File.WriteAllLines(path, [Identity, Header, "intervening", Tail,
            traditional, Tail.Replace("to queue", "not queued"), Tail,
            Header, Tail.Replace(Name, "Player=X"), traditional, Tail.Replace(Name, "A AccountId: 123456"),
            Header.Replace(Display, "A PlayerHandle: X"), Tail, traditional.Replace(Display, "A PlayerName: X"), Tail,
            Header, Line, Header, Tail]);
        var rows = GameplayHistoryScanner.ScanBlueprints(path, Handle).Records;
        Check(rows.Length == 7 && rows.Take(5).All(r => r is { Name: Display, NameEn: null }) &&
            rows[0].NotificationId == null && rows[1].NotificationId == null && rows[2].NotificationId == "0000" &&
            rows[5].Name == Name && rows[6].NameEn == Name, "one successor only and independent next notification");
    }

    private static async Task LocalizedKeyUpgrade(string root)
    {
        await using var store = new LocalBlueprintRecords(root);
        var old = new BlueprintReceipt(Display, At, "0000", null, null, null);
        var named = old with { Name = Display.Replace(" / ", "   / "), NameEn = Name };
        var other = old with { Name = "Other" };
        await store.MergeAsync(Owner, [old, other], () => true);
        BridgeEnvelope Page(BlueprintSnapshot data, string? cursor = null) => BlueprintPage.Read(
            BridgeEnvelope.Request("blueprintRecords.read", Guid.NewGuid().ToString("N"), 1,
                new { schemaVersion = 1, limit = 1, cursor }, Owner), data, null).Response;
        var cursor = Page(await store.ReadAsync(Owner)).Payload.GetProperty("nextCursor").GetString();
        Check(await store.MergeAsync(Owner, [named], () => true) == (0, 1), "enrich without increment");
        var snapshot = await store.ReadAsync(Owner);
        Check(snapshot.Records.Single(r => r.Name == Display) is { NameEn: Name, Count: 1 } &&
            Page(snapshot, cursor).Error?.Code == "blueprintRecords.invalidCursor", "upgrade invalidates digest");
        var next = old with { NotificationId = "0001", At = At.AddSeconds(1) };
        Check(await store.MergeAsync(Owner, [old, next, named with { NotificationId = "0001" },
            BlueprintReceipt.Parse(Line, At)!], () => true) == (1, 3), "replay in either language");
        Check((await store.ReadAsync(Owner)).Records.Single(r => r.Name == Display).Count == 2, "new id counted once");

        await using var englishFirst = new LocalBlueprintRecords(Path.Combine(root, "english-first"));
        Check(await englishFirst.MergeAsync(Owner, [BlueprintReceipt.Parse(Line, At)!, named], () => true) == (1, 1),
            "English first learns the localized display on duplicate");
        Check(await englishFirst.MergeAsync(Owner, [old, next], () => true) == (1, 1) &&
            (await englishFirst.ReadAsync(Owner)).Records.Single() is { NameEn: Name, Count: 2 },
            "display-only receipts resolve after reopening English-first snapshot");

        var cn = BlueprintReceipt.Normalize(Display);
        var en = BlueprintReceipt.Normalize(Name);
        var split = new BlueprintSnapshot([new(cn, Display, At, At, 1, "live", null, null, null),
            new(en, Display, At, next.At, 2, "import", null, null, null, Name)], true,
            [old.Fingerprint(cn), named.Fingerprint(en), next.Fingerprint(en)]);
        File.WriteAllBytes(Path.Combine(store.DirectoryFor(Owner), LocalBlueprintRecords.FileName),
            JsonSerializer.SerializeToUtf8Bytes(split, BridgeProtocol.JsonOptions));
        Check((await store.ReadAsync(Owner)).Records.Single() is { Count: 3, NameEn: Name }, "read split aggregates");
        await store.MergeAsync(Owner, [named, old, next], () => true);
        var repaired = await store.ReadAsync(Owner);
        Check(repaired.Records.Single() is { Count: 2, NameEn: Name } && repaired.Seen.Count == 2,
            "replay proves overlap between legacy hashes");
    }

    private static void NameBoundaries()
    {
        foreach (var bad in new[] { @"A | Player=X | C:\Synthetic\Game.log", "A | X", "Player=X", "key=value",
            "A [X]", "A [", "Game.LOG", @"C:\Synthetic", "C:/Synthetic", "../file", @"..\file", @"\\host\file", "A mYUsErKey: X", "/tmp", "a\u0001b",
            "a\tb", "\tA", "abc/def/file", new string('名', 121) })
            Check(BlueprintReceipt.Parse(Line.Replace(Name, bad), At) is null, "unsafe name");
        foreach (var good in new[] { "中文蓝图", "Foo Bar", "Idris-P", "Named Edition", "Valkyrie Identity",
            "A/B", "A/ B", "A /B", "Pilot’s A-1 (Mk. II) B C & D", new string('名', 120) })
            Check(BlueprintReceipt.Parse(Line.Replace(Name, good), At)?.Name == good, "safe name");
        Check(BlueprintReceipt.Parse("chat " + Line, At) is null, "embedded notification");
    }

    private static async Task ReusedNotificationAndLegacySnapshot(string root)
    {
        await using var store = new LocalBlueprintRecords(root);
        var first = BlueprintReceipt.Parse(Line, At)!;
        var second = BlueprintReceipt.Parse(Line.Replace(Name, "另一张蓝图"), At)!;
        store.Observe(Owner, [first], () => true);
        await store.FlushAsync();
        Check(await store.MergeAsync(Owner, [first with { Name = " synthetic  BLUEPRINT A " }, second],
            () => true) == (1, 1), "same ID, distinct names and cross-source duplicate");
        var snapshot = await store.ReadAsync(Owner);
        Check(snapshot.Records.Length == 2 && snapshot.Records.All(r => r.Count == 1), "one receipt per name");
        var path = Path.Combine(store.DirectoryFor(Owner), LocalBlueprintRecords.FileName);
        var bad = snapshot.Records[1] with { Name = "A | Player=X", Key = "A | PLAYER=X" };
        snapshot.Records[1] = bad;
        File.WriteAllBytes(path, JsonSerializer.SerializeToUtf8Bytes(snapshot, BridgeProtocol.JsonOptions));
        var clean = await store.ReadAsync(Owner);
        Check(clean.DroppedRows == 1 && clean.DiscardedReceipts == 1 && clean.Records.Single().Name == Name,
            "discard bad legacy row without losing valid sibling");
        await store.MergeAsync(Owner, [first with { Name = "New" }], () => true);
        Check((await store.ReadAsync(Owner)).Records.Length == 2 && !File.ReadAllText(path).Contains("Player"),
            "filtered snapshot survives rewrite");
    }

    private static async Task Storage(string root)
    {
        await using var store = new LocalBlueprintRecords(root);
        var dir = store.DirectoryFor(Owner);
        var path = Path.Combine(dir, LocalBlueprintRecords.FileName);
        var receipt = BlueprintReceipt.Parse(Line, At)!;
        store.Observe(Owner, [receipt, receipt with { At = At.AddSeconds(1) }], () => true);
        await store.FlushAsync();
        Check(store.WriteFailures == 0 && (await store.ReadAsync(Owner)).Records.Single().Count == 1, "live dedup");
        var older = receipt with { Name = " synthetic   BLUEPRINT a ", At = At.AddDays(-1), NotificationId = null };
        Check(await store.MergeAsync(Owner, [receipt, older, older], () => true) == (1, 2), "dedup across imports");
        var snapshot = await store.ReadAsync(Owner);
        var row = snapshot.Records.Single();
        Check(snapshot.Imported && row is { Count: 2, Name: Name, Source: "live" } &&
            row.FirstReceivedAt == older.At && row.LastReceivedAt == At, "first spelling, range and count");
        Check((await store.ReadAsync(new("test", "synthetic", "other"))).Records.Length == 0, "isolated account");
        var original = File.ReadAllText(path);
        Check(!original.Contains("SHUDEvent") && !original.Contains(Owner.Subject) && !original.Contains(Handle), "no raw evidence");
        try
        {
            await store.MergeAsync(Owner, [older with { At = At.AddDays(-2) }],
                () => !Directory.EnumerateFiles(dir, "*.tmp").Any());
            throw new Exception("cancel ignored");
        }
        catch (OperationCanceledException) { }
        Check(original == File.ReadAllText(path) && !Directory.EnumerateFiles(dir, "*.tmp").Any(), "atomic cancellation");
        File.WriteAllText(path, "{");
        Check((await store.ReadAsync(Owner)).Records.Single().Count == 1 &&
            Directory.EnumerateFiles(dir, "*.corrupt").Any(), "quarantine and recover previous snapshot");
        await store.MergeAsync(Owner, [older], () => true);
        Check((await store.ReadAsync(Owner)).Records.Single().Count == 2, "rewrite after recovery");
    }

    private static async Task Import(string root)
    {
        var live = Directory.CreateDirectory(Path.Combine(root, "LIVE")).FullName;
        var path = Path.Combine(live, "Game.log");
        File.WriteAllLines(path, [Identity, Line.Replace(Name, @"A | Player=X | C:\Synthetic\Game.log"),
            Line.Replace(Name, new string('X', 121)), Line.Replace(Name, "A\tB"), Line]);
        Check(GameplayHistoryScanner.ScanBlueprints(path, Handle).Records.Length == 1, "no backups required");
        var backups = Directory.CreateDirectory(Path.Combine(live, "logbackups")).FullName;
        File.WriteAllLines(Path.Combine(backups, "a.log"), [Line, Identity, Line.Replace("Added", "Removed")]);
        File.WriteAllLines(Path.Combine(backups, "b.log"), [Identity, Line, Identity.Replace(Handle, "Synthetic_B")]);
        File.WriteAllLines(Path.Combine(backups, "c.log"), [Line]);
        var done = new List<int>();
        var scan = GameplayHistoryScanner.ScanBlueprints(path, Handle, progress: p =>
        {
            if (p.ProcessedFiles > 0 && !done.Contains(p.ProcessedFiles)) done.Add(p.ProcessedFiles);
        });
        Check(scan.FilesScanned == 4 && scan.FilesSkipped == 2 && scan.Records.Length == 2 &&
            done.SequenceEqual([1, 2, 3, 4]), "current, archive, mixed and missing identity");
        Check(GameplayHistoryScanner.ScanBlueprints(path, "Synthetic_C").Records.Length == 0, "foreign identity");
        using var cancel = new CancellationTokenSource();
        try
        {
            GameplayHistoryScanner.ScanBlueprints(path, Handle, cancel.Token, p => { if (p.ProcessedFiles == 1) cancel.Cancel(); });
            throw new Exception("scan cancel ignored");
        }
        catch (OperationCanceledException) { }

        string? verified = null;
        await using var runtime = new BlueprintRecordsRuntime(new(Path.Combine(root, "bridge")), () => (Owner, 1),
            () => null, () => verified, () => path);
        async Task<BridgeEnvelope> Call(string operation, object? body = null) =>
            (await runtime.DispatchAsync(BridgeEnvelope.Request("blueprintRecords." + operation,
                Guid.NewGuid().ToString("N"), 1, body ?? new { schemaVersion = 1 }, Owner))).Response;
        Check((await Call("importStart")).Error?.Code == "blueprintRecords.unavailable", "unverified");
        verified = Handle;
        Check((await Call("importCancel", new { schemaVersion = 1, scanId = "bad" })).Error?.Code ==
            "blueprintRecords.invalidRequest", "strict scan ID");
        var scanner = runtime.Scanner;
        runtime.Scanner = (_, _, token, _) =>
        {
            token.WaitHandle.WaitOne(TimeSpan.FromSeconds(10));
            token.ThrowIfCancellationRequested();
            throw new TimeoutException();
        };
        var pending = (await Call("importStart")).Payload.GetProperty("scanId").GetString();
        Check((await Call("importCancel", new { schemaVersion = 1, scanId = pending })).Payload
            .GetProperty("cancelled").GetBoolean(), "cancel accepted");
        using var wait = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        while ((await Call("importRead", new { schemaVersion = 1, scanId = pending })).Payload
            .GetProperty("phase").GetString() != "cancelled") await Task.Delay(10, wait.Token);
        Check(!(await Call("read")).Payload.GetProperty("imported").GetBoolean(), "cancel did not commit");
        runtime.Scanner = scanner;
        var scanId = (await Call("importStart")).Payload.GetProperty("scanId").GetString();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        while (true)
        {
            var status = (await Call("importRead", new { schemaVersion = 1, scanId })).Payload;
            var phase = status.GetProperty("phase").GetString();
            if (phase == "done") break;
            Check(phase is "discovering" or "scanning", "scan failed");
            await Task.Delay(10, timeout.Token);
        }
        var read = (await Call("read")).Payload;
        Check(read.GetProperty("partial").GetBoolean() && read.GetProperty("imported").GetBoolean() &&
            read.GetProperty("total").GetInt32() == 1 && read.GetProperty("records")[0].GetProperty("count").GetInt32() == 1 &&
            !read.TryGetProperty("seen", out _), "bridge payload");
        foreach (var op in new[] { "read", "importStart", "importRead", "importCancel" })
            Check(FlutterRequestRoutingTests.Owner("blueprintRecords." + op) == "_account", "account route");
        Check(AccountBridgeRuntime.AdvertisedCapabilities.Contains("blueprintRecords.import"), "capability");
    }

    internal static async Task BridgeLargeFramePaging()
    {
        var root = Directory.CreateTempSubdirectory("sb-blueprint-pages-").FullName;
        try
        {
            var store = new LocalBlueprintRecords(root);
            await using var runtime = new BlueprintRecordsRuntime(store, () => (Owner, 1), () => null, () => Handle, () => null);
            var receipts = Enumerable.Range(0, 1500).Select(i => new BlueprintReceipt(
                new string('合', 110) + i.ToString("D4"), At.AddSeconds(i % 2), "0000", null, null, null)).ToArray();
            await store.MergeAsync(Owner, receipts, () => true);
            var expected = receipts.Select(r => new BlueprintRow(BlueprintReceipt.Normalize(r.Name), r.Name,
                r.At, r.At, 1, "import", null, null, null))
                .OrderByDescending(r => r.LastReceivedAt).ThenBy(r => r.Key, StringComparer.Ordinal).ToArray();
            Check(JsonSerializer.SerializeToUtf8Bytes(expected, BridgeProtocol.JsonOptions).Length > BridgeProtocol.MaximumFrameBytes,
                "fixture exceeds ordinary frame");
            var codec = typeof(BridgeEnvelope).Assembly.GetType("StarBridge.NativeBridge.BridgeWireCodec", true)!;
            const BindingFlags flags = BindingFlags.NonPublic | BindingFlags.Static;
            var write = codec.GetMethod("WriteFrameAsync", flags)!;
            var read = codec.GetMethod("ReadFrameAsync", flags)!;
            async Task<BridgeEnvelope> RoundTrip(BridgeEnvelope frame)
            {
                using var stream = new MemoryStream();
                await (ValueTask)write.Invoke(null, [stream, frame, CancellationToken.None])!;
                Check(stream.Length - sizeof(int) < BridgeProtocol.MaximumFrameBytes, "ordinary frame");
                stream.Position = 0;
                return (await (ValueTask<BridgeEnvelope?>)read.Invoke(null, [stream, CancellationToken.None])!)!;
            }
            async Task<BridgeEnvelope> Call(object body)
            {
                var request = BridgeEnvelope.Request("blueprintRecords.read", Guid.NewGuid().ToString("N"), 1, body, Owner);
                return await RoundTrip((await runtime.DispatchAsync(await RoundTrip(request))).Response);
            }
            var actual = new List<BlueprintRow>();
            string? cursor = null, first = null;
            do
            {
                var response = await Call(new { schemaVersion = 1, cursor });
                var page = response.Payload;
                var rows = page.GetProperty("records").Deserialize<BlueprintRow[]>(BridgeProtocol.JsonOptions)!;
                actual.AddRange(rows);
                Check(rows.Length > 0 && actual.Count <= expected.Length && page.GetProperty("total").GetInt32() == expected.Length,
                    "page progress and total");
                cursor = page.TryGetProperty("nextCursor", out var next) ? next.GetString() : null;
                first ??= cursor;
            } while (cursor != null);
            Check(first != null && actual.SequenceEqual(expected), "complete ordered round trip");
            var changed = first![..^1] + (first[^1] == 'A' ? "B" : "A");
            foreach (var bad in new[] { changed, "7FFFFFFF" + first[8..], "bad" })
                Check((await Call(new { schemaVersion = 1, cursor = bad })).Error?.Code == "blueprintRecords.invalidCursor",
                    "tampered or out of range");
            Check((await Call(new { schemaVersion = 1, limit = 1 })).Payload.GetProperty("records").GetArrayLength() == 1,
                "limit respected");
            Check((await Call(new { schemaVersion = 1, limit = 4097 })).Error?.Code == "blueprintRecords.invalidRequest",
                "limit capped");
            await store.MergeAsync(Owner, [receipts[0] with { Name = "Added" }], () => true);
            Check((await Call(new { schemaVersion = 1, cursor = first })).Error?.Code == "blueprintRecords.invalidCursor",
                "stale cursor");
        }
        finally { Directory.Delete(root, true); }
    }

    private static void Installer()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root != null && !File.Exists(Path.Combine(root.FullName, "StarBridge.sln"))) root = root.Parent;
        var installer = Path.Combine(root!.FullName, "installer");
        // The public source leaves the installer out. The other checks still count.
        if (!Directory.Exists(installer))
        {
            new RestrictedSampleAbsentException("installer", "source").Report("blueprint records installer entries");
            return;
        }
        Check(File.ReadAllText(Path.Combine(installer, "FlutterDataEntries.iss")).Contains("|blueprint-records-v1|"),
            "product data cleanup");
        var row = File.ReadLines(Path.Combine(installer, "FlutterDataRootLedger.tsv"))
            .Single(s => s.StartsWith("blueprint-records-v1\tdir\tdelete\tdata\t")).Split('\t');
        var source = row[4].Split(':');
        Check(File.ReadLines(Path.Combine(root.FullName, source[0])).ElementAt(int.Parse(source[1]) - 1)
            .Contains("\"blueprint-records-v1\""), "ledger literal");
    }
}