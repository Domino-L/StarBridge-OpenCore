using StarBridge.Core.Overlay;
using StarBridge.HostRuntime.Overlay;

/// <summary>
/// 0.7.3 (11-13 user, "背景可以"): a block's background opacity is the plate's real opacity (100% = solid). Before, 100%
/// drew only a faint plate, so each value the user saved is read once at 15% of itself (it looks as before), written so
/// with the next write together with a marker, and never scaled again; files shipped with the client are always read
/// that way.
/// </summary>
internal static class OverlayBackgroundScaleTests
{
    internal static void Run()
    {
        Rules();
        StoredCsv(enableSourcePresets: false);
        StoredCsv(enableSourcePresets: true);
        Shipped();
        Interrupted();
        V2MoveKeepsCsv();
        V2MoveKeepsVisorSidecar();
        CurrentAppearanceMigration();
        Console.WriteLine("PASS overlay background scale");
    }

    private static Dictionary<string, byte[]> Csv(string root) => Directory.GetFiles(root)
        .Where(path => Path.GetFileName(path).StartsWith("overlay.", StringComparison.Ordinal) &&
                       (path.EndsWith(".settings", StringComparison.Ordinal) || path.EndsWith(".layout", StringComparison.Ordinal)))
        .ToDictionary(path => path, File.ReadAllBytes);

    /// <summary>
    /// Review CX-OVERLAY-M94-MIGRATION-R1: the v2 move writes the background scaling and the moved overall opacity only into
    /// the v2 documents; the earlier CSV files stay byte for byte (0.7.2.1 reads them as they were).
    /// </summary>
    private static void V2MoveKeepsCsv()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-background-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var oldDefault = InformationOverlayDefaults.LegacyDefaultOpacity(InformationOverlayPresetCodec.DefaultPresetId);
            File.WriteAllText(Path.Combine(root, "overlay.settings"),
                (OverlayDisplaySettings.Default with { Opacity = oldDefault, EventNotificationBackgroundOpacity = 1.0, ShowChat = false }).Serialize());
            File.WriteAllText(Path.Combine(root, "overlay.layout"), InformationOverlayLayoutItem.SerializeMany(
                InformationOverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload)
                    .Select(item => new InformationOverlayLayoutItem(item.Key, item.X, item.Y, item.Width, item.Height,
                        item.HorizontalAnchor, item.VerticalAnchor, item.IsLocked, item.TextOpacity, 1.0, item.DecorationOpacity))));
            var csv = Csv(root);
            var state = new OverlayWorkspaceStore(root, enableSourcePresets: true).Load();
            var document = Path.Combine(root, $"overlay.{state.ActivePresetId}.workspace.json");
            Check(File.Exists(document) && File.Exists(Path.Combine(root, OverlayWorkspaceStore.BackgroundMarkerFile)) &&
                  File.Exists(Path.Combine(root, OverlayWorkspaceStore.MigrationMarkerFile)),
                "the v2 move writes the document and both markers");
            Check(csv.All(pair => File.ReadAllBytes(pair.Key).SequenceEqual(pair.Value)) && Csv(root).Count == csv.Count,
                "the v2 move leaves the earlier CSV files byte for byte, old overall opacity included");
            Check(state.Settings.EventNotificationBackgroundOpacity == 0.35 && state.Layout.All(item => item.BackgroundOpacity == (item.Key == "Chat" ? 0.35 : 0.15)) &&
                  !state.Settings.ShowChat, "the moved preset reads at the old look");
            var reopened = new OverlayWorkspaceStore(root, enableSourcePresets: true).Load();
            Check(reopened.Settings.EventNotificationBackgroundOpacity == 0.35 && reopened.Layout.All(item => item.BackgroundOpacity == (item.Key == "Chat" ? 0.35 : 0.15)) &&
                  reopened.Settings.Opacity == state.Settings.Opacity,
                "the v2 document is not scaled again");
        }
        finally
        {
            Directory.Delete(root, true);
        }
    }

    /// <summary>
    /// Review CX-OVERLAY-M94-MIGRATION-R1: a v2 preset written before the marker (with its visor sidecar) is scaled once when
    /// another preset's CSV is moved; its sidecar goes with it, so the visor settings stay.
    /// </summary>
    private static void V2MoveKeepsVisorSidecar()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-background-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var store = new OverlayWorkspaceStore(root, enableSourcePresets: true);
            var state = store.Load();
            state = store.Apply(new(state.Revision, OverlayWorkspaceMutationKind.SaveActive,
                Settings: state.Settings with { VisorChatPlate = false, VisorHolidayGold = true, EventNotificationBackgroundOpacity = 1.0 },
                Layout: WithBackground(state.Layout, 1), RenderMode: state.RenderMode, Hotkey: state.Hotkey));
            var active = state.ActivePresetId;
            // as an earlier build left it: no background marker, so this document is on the old scale
            File.Delete(Path.Combine(root, OverlayWorkspaceStore.BackgroundMarkerFile));
            File.Delete(Path.Combine(root, OverlayWorkspaceStore.Background074File));
            File.WriteAllText(Path.Combine(root, "overlay.presets"), InformationOverlayPresetCodec.SerializeManifest(
                [new(active, "Default"), new("second", "Second")]));
            File.WriteAllText(Path.Combine(root, "overlay.second.settings"),
                (OverlayDisplaySettings.Default with { EventNotificationBackgroundOpacity = 1.0 }).Serialize());
            var csv = Csv(root);
            var moved = new OverlayWorkspaceStore(root, enableSourcePresets: true).Load();
            var first = moved.Presets.Single(preset => preset.Id == active);
            Check(File.Exists(Path.Combine(root, "overlay.second.workspace.json")) &&
                  File.Exists(Path.Combine(root, OverlayWorkspaceStore.BackgroundMarkerFile)),
                "the second preset is moved, with the marker");
            Check(!first.Settings.VisorChatPlate && first.Settings.VisorHolidayGold &&
                  first.Settings.EventNotificationBackgroundOpacity == 0.35 &&
                  first.Layout.All(item => item.BackgroundOpacity == (item.Key switch { "Members" => 0.13, "Notice" => 0.36, "Chat" => 0.35, _ => 0.15 })),
                "the earlier v2 preset keeps its visor settings and is scaled once");
            var reopened = new OverlayWorkspaceStore(root, enableSourcePresets: true).Load().Presets.Single(preset => preset.Id == active);
            Check(!reopened.Settings.VisorChatPlate && reopened.Settings.VisorHolidayGold &&
                  reopened.Settings.EventNotificationBackgroundOpacity == 0.35 &&
                  reopened.Layout.Select(item => item.BackgroundOpacity).SequenceEqual(first.Layout.Select(item => item.BackgroundOpacity)),
                "after the move the visor sidecar still matches its document and nothing is scaled again");
            Check(csv.All(pair => File.ReadAllBytes(pair.Key).SequenceEqual(pair.Value)), "the move leaves the CSV files as they were");
        }
        finally
        {
            Directory.Delete(root, true);
        }
    }

    private static void Rules()
    {
        Check(InformationOverlayDefaults.ScaleLegacyBackground(1.0) == 0.15 &&
              InformationOverlayDefaults.ScaleLegacyBackground(0.5) == 0.08 &&
              InformationOverlayDefaults.ScaleLegacyBackground(0) == 0,
            "an old value reads at 15% of itself (100% -> 15%, 50% -> 8%)");
        Check(InformationOverlayDefaults.CreateLayout(InformationOverlayPresetCodec.DefaultPresetId).All(item => item.BackgroundOpacity == 0.35) &&
              InformationOverlayDefaults.CreateSettings(InformationOverlayPresetCodec.DefaultPresetId).EventNotificationBackgroundOpacity == 0.35 &&
              InformationOverlayDefaults.CreateSettings("second").EventNotificationBackgroundOpacity == 0.35,
            "every new preset starts at 35%");
    }

    private static void StoredCsv(bool enableSourcePresets)
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-background-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var tag = $" (source presets {enableSourcePresets})";
            File.WriteAllText(Path.Combine(root, "overlay.preset1.settings"),
                (OverlayDisplaySettings.Default with { EventNotificationBackgroundOpacity = 1.0, ShowChat = false }).Serialize());
            File.WriteAllText(Path.Combine(root, "overlay.preset1.layout"), InformationOverlayLayoutItem.SerializeMany(
                InformationOverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload)
                    .Select(item => new InformationOverlayLayoutItem(item.Key, item.X, item.Y, item.Width, item.Height,
                        item.HorizontalAnchor, item.VerticalAnchor, item.IsLocked, item.TextOpacity, 1.0, item.DecorationOpacity))));
            var store = new OverlayWorkspaceStore(root, enableSourcePresets: enableSourcePresets);
            var state = store.Load();
            Check(state.Settings.EventNotificationBackgroundOpacity == 0.35 && state.Layout.All(item => item.BackgroundOpacity == (item.Key == "Chat" ? 0.35 : 0.15)),
                "the old 100% becomes 15% in 0.7.3 storage and matching factory values become 35% in the UI" + tag);
            // the next write keeps it and marks the scaling as done
            state = store.Apply(new(state.Revision, OverlayWorkspaceMutationKind.SaveActive, Settings: state.Settings with { ShowChat = true },
                Layout: state.Layout, RenderMode: state.RenderMode, Hotkey: state.Hotkey));
            var reopened = new OverlayWorkspaceStore(root, enableSourcePresets: enableSourcePresets).Load();
            Check(File.Exists(Path.Combine(root, OverlayWorkspaceStore.BackgroundMarkerFile)) &&
                  reopened.Settings.EventNotificationBackgroundOpacity == 0.35 && reopened.Layout.All(item => item.BackgroundOpacity == (item.Key == "Chat" ? 0.35 : 0.15)) &&
                  reopened.Settings.ShowChat,
                "after the next write it is not scaled again" + tag);
            // the user now chooses a solid plate: it stays
            var solid = reopened.Layout.Select(item => new InformationOverlayLayoutItem(item.Key, item.X, item.Y, item.Width, item.Height,
                item.HorizontalAnchor, item.VerticalAnchor, item.IsLocked, item.TextOpacity, 1.0, item.DecorationOpacity)).ToArray();
            store.Apply(new(reopened.Revision, OverlayWorkspaceMutationKind.SaveActive, Settings: reopened.Settings, Layout: solid,
                RenderMode: reopened.RenderMode, Hotkey: reopened.Hotkey));
            var again = new OverlayWorkspaceStore(root, enableSourcePresets: enableSourcePresets).Load();
            Check(again.Layout.All(item => item.BackgroundOpacity == 1.0), "a solid plate chosen afterwards stays at 100%" + tag);
        }
        finally
        {
            Directory.Delete(root, true);
        }
    }

    /// <summary>
    /// Review CX-OVERLAY-TIDY-R3: a user past the earlier 0.7.3 move has its marker already; a crash while the background
    /// scaling is written (its marker in place, the scaled file not) is finished from the journal, never scaled twice.
    /// </summary>
    private static void Interrupted()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-background-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var file = "overlay.preset1.settings";
            File.WriteAllText(Path.Combine(root, OverlayWorkspaceStore.MigrationMarkerFile), "1");
            File.WriteAllText(Path.Combine(root, file),
                (OverlayDisplaySettings.Default with { EventNotificationBackgroundOpacity = 1.0, ShowChat = false }).Serialize());
            File.WriteAllText(Path.Combine(root, OverlayWorkspaceStore.BackgroundMarkerFile), "1");
            File.WriteAllText(Path.Combine(root, OverlayWorkspaceStore.MigrationJournalFile), System.Text.Json.JsonSerializer.Serialize(new
            {
                Writes = new Dictionary<string, string>
                {
                    [file] = (OverlayDisplaySettings.Default with { EventNotificationBackgroundOpacity = 0.15, ShowChat = false }).Serialize(),
                    [OverlayWorkspaceStore.BackgroundMarkerFile] = "1",
                },
                Binary = new Dictionary<string, string>(),
                Deletes = new List<string>(),
            }));
            var state = new OverlayWorkspaceStore(root).Load();
            Check(state.Settings.EventNotificationBackgroundOpacity == 0.35 && !state.Settings.ShowChat &&
                  !File.Exists(Path.Combine(root, OverlayWorkspaceStore.MigrationJournalFile)) &&
                  new OverlayWorkspaceStore(root).Load().Settings.EventNotificationBackgroundOpacity == 0.35,
                "an interrupted journal restores the old 15% default and the new UI shows 35%");
        }
        finally
        {
            Directory.Delete(root, true);
        }
    }

    private static void Shipped()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-background-" + Guid.NewGuid().ToString("N"));
        var shipped = Path.Combine(root, "config");
        var data = Path.Combine(root, "data");
        Directory.CreateDirectory(shipped);
        Directory.CreateDirectory(data);
        try
        {
            // a shipped layout without opacities (each reads 100%, the old faint plate)
            File.WriteAllText(Path.Combine(shipped, "overlay.layout"), "Notice,0.34,0.02,0.3346,0.0795;Members,0,0.5703,0.144,0.1797");
            File.WriteAllText(Path.Combine(data, OverlayWorkspaceStore.BackgroundMarkerFile), "1");
            var state = new OverlayWorkspaceStore(data, shipped).Load();
            Check(state.Layout.Single(item => item.Key == "Members").BackgroundOpacity == 0.13,
                "a file shipped with the client always reads at the old look, marker or not");
            var v2 = new OverlayWorkspaceStore(data, shipped, enableSourcePresets: true, overlayFolder: "overlay-v2").Load();
            Check(v2.Layout.All(item => item.BackgroundOpacity == 0.35) && v2.Settings.EventNotificationBackgroundOpacity == 0.35,
                "a fresh v2 workspace fills missing packaged background values with 35%");
        }
        finally
        {
            Directory.Delete(root, true);
        }
    }

    private static void CurrentAppearanceMigration()
    {
        (OverlaySkin Look, double Team, double Events, double Top)[] expected =
        [
            // 0.7.3 drew every visor preset with the default visor, so every look converts on its curve
            (OverlaySkin.Visor, 0.49, 0.49, 0.62),
            (OverlaySkin.NightShadow, 0.49, 0.49, 0.62),
            (OverlaySkin.Verdict, 0.49, 0.49, 0.62),
        ];
        foreach (var (look, team, events, top) in expected)
        {
            var root = Path.Combine(Path.GetTempPath(), "sb-background-074-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            try
            {
                var settingsFile = Path.Combine(root, "overlay.preset1.settings");
                var layoutFile = Path.Combine(root, "overlay.preset1.layout");
                var display = InformationOverlayDefaults.DefaultSettings with
                {
                    Skin = OverlaySkin.Visor, RequestedSkin = look, EventNotificationBackgroundOpacity = 0.15,
                };
                var factory = InformationOverlayDefaults.CreateLayout("preset1");
                File.WriteAllText(settingsFile, display.Serialize());
                File.WriteAllText(layoutFile, InformationOverlayLayoutItem.SerializeMany(factory.Select(item =>
                    WithBackground([item], item.Key == "Chat" ? 0.15 : 0.08)[0])));
                File.WriteAllText(Path.Combine(root, OverlayWorkspaceStore.MigrationMarkerFile), "1");
                File.WriteAllText(Path.Combine(root, OverlayWorkspaceStore.BackgroundMarkerFile), "1");

                var store = new OverlayWorkspaceStore(root);
                var untouched = store.Load();
                Check(untouched.Settings.EventNotificationBackgroundOpacity == 0.35 && untouched.Layout.All(item => item.BackgroundOpacity == 0.35),
                    $"unslid 0.7.3 factory values become 35% under {look}");
                var settings = (display with { EventNotificationBackgroundOpacity = 0.50 }).Serialize();
                var layout = InformationOverlayLayoutItem.SerializeMany(WithBackground(factory, 0.50));
                File.WriteAllText(settingsFile, settings);
                File.WriteAllText(layoutFile, layout);
                var state = store.Load();
                double Of(string key) => state.Layout.Single(item => item.Key == key).BackgroundOpacity;
                Check(Of("Members") == team && Of("Chat") == team && Of("Notice") == top && Of("Squads") == 0.50 &&
                    state.Settings.EventNotificationBackgroundOpacity == events, $"legacy 50% follows {look}'s former plate curve");
                Check(File.ReadAllText(settingsFile) == settings && File.ReadAllText(layoutFile) == layout &&
                    !File.Exists(Path.Combine(root, OverlayWorkspaceStore.Background074File)), "loading 0.7.3 data does not write 0.7.4 files");

                state = store.Apply(new(state.Revision, OverlayWorkspaceMutationKind.SaveActive,
                    Settings: state.Settings with { RequestedSkin = OverlaySkin.Visor }, Layout: state.Layout,
                    RenderMode: state.RenderMode, Hotkey: state.Hotkey));
                Check(Of("Members") == team && Of("Notice") == top && state.Settings.EventNotificationBackgroundOpacity == events,
                    "changing the appearance keeps the new opacities");
                var rollback = OverlayDisplaySettings.Parse(File.ReadAllText(settingsFile));
                Check(rollback.EventNotificationBackgroundOpacity == (events == 0.49 ? 0.50 : 0.63),
                    "changing the appearance stores the inverse of the new appearance");
            }
            finally
            {
                Directory.Delete(root, true);
            }
        }
    }

    private static InformationOverlayLayoutItem[] WithBackground(IEnumerable<InformationOverlayLayoutItem> layout, double opacity) =>
        layout.Select(item => new InformationOverlayLayoutItem(item.Key, item.X, item.Y, item.Width, item.Height,
            item.HorizontalAnchor, item.VerticalAnchor, item.IsLocked, item.TextOpacity, opacity, item.DecorationOpacity)).ToArray();


    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
