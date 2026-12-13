using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.Core.Overlay;
using StarBridge.HostRuntime.Overlay;

// 0.7.4 W5 (夜影 entry, effects spec 12; package W5V3-P1): the choice is saved as the visor plus requestedSkin
// NightShadow, and also kept in a file 0.7.3 never reads or writes, so a rollback to 0.7.3 (whose settings page
// rewrites requestedSkin to the visor on its next save) loses nothing. Users of the earlier 夜影 are switched to the
// new 夜影 once; the one-time line is remembered on its own. Temporary folders only.
internal static class OverlayVisorAppearanceStoreTests
{
    internal static Task Run()
    {
        CheckNightfallRollback();
        CheckVerdictMigrationAndRollback();
        // Choosing 夜影 is kept; a 0.7.3 save (main settings back to visor/visor, the kept file untouched) is undone.
        WithRoot(root =>
        {
            var state = V2(root).Load();
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.NightShadow }));
            Check(Chose(state, OverlaySkin.NightShadow) && !state.NightShadowNotice, "choosing 夜影 is saved, with no line");
            var kept = Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.AppearanceFile);
            Check(File.Exists(kept) && File.ReadAllText(kept).Contains("NightShadow", StringComparison.Ordinal), "the choice is kept beside it");
            Check(Chose(V2(root).Load(), OverlaySkin.NightShadow), "read back as 夜影");

            var legacy = LegacyV2(root);
            var old = legacy.Load();
            SaveWith073Sidecar(root, old, old.Settings with { RequestedSkin = OverlaySkin.Visor, Opacity = 0.6 });
            state = V2(root).Load();
            Check(Chose(state, OverlaySkin.NightShadow) && Math.Abs(state.Settings.Opacity - 0.6) < 0.001 && !state.NightShadowNotice,
                "after a 0.7.3 save, 夜影 comes back (no line), the other change stays");

            // Back to the visor projection in this version: it stays the visor projection.
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.Visor }));
            Check(Chose(state, OverlaySkin.Visor) && Chose(V2(root).Load(), OverlaySkin.Visor), "back to the visor stays the visor");
            Check(File.ReadAllText(kept).Contains("\"Visor\"", StringComparison.Ordinal), "the kept file says the visor too");

            // Two ways: 夜影 again, then the visor, then 夜影: the last choice wins.
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.NightShadow }));
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.Visor }));
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.NightShadow }));
            Check(Chose(V2(root).Load(), OverlaySkin.NightShadow), "the last choice wins");

            // A damaged kept file counts as none: the main settings decide.
            File.WriteAllText(kept, "{ not json");
            Check(Chose(V2(root).Load(), OverlaySkin.NightShadow), "a damaged kept file: the main settings decide (夜影 saved there)");
            state = V2(root).Load();
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.Visor }));
            File.WriteAllText(kept, "{ not json");
            Check(Chose(V2(root).Load(), OverlaySkin.Visor), "a damaged kept file never brings 夜影 back");
        });

        // The atmosphere choice survives a 0.7.3 rewrite, including P1b files with retired edge data.
        WithRoot(root =>
        {
            var store = V2(root);
            var state = store.Load();
            Check(state.Settings.VisorModuleAtmosphere, "atmosphere starts on");
            state = store.Apply(Save(state, state.Settings with
            {
                RequestedSkin = OverlaySkin.NightShadow, VisorModuleAtmosphere = false,
            }));
            var path = V2File(root, OverlayWorkspaceStore.AppearanceFile);
            var node = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path))!.AsObject();
            node["screenEdges"] = new System.Text.Json.Nodes.JsonObject { [state.ActivePresetId] = false };
            File.WriteAllText(path, node.ToJsonString());

            var legacy = LegacyV2(root);
            var old = legacy.Load();
            SaveWith073Sidecar(root, old, old.Settings with
            {
                RequestedSkin = OverlaySkin.Visor,
            });
            var sidecar = V2File(root, $"overlay.{state.ActivePresetId}.visor.json");
            Check(!File.ReadAllText(sidecar).Contains("visorModuleAtmosphere", StringComparison.Ordinal), "the 0.7.3 sidecar omits module atmosphere");
            state = store.Load();
            Check(Chose(state, OverlaySkin.NightShadow) && !state.Settings.VisorModuleAtmosphere,
                "the kept appearance and atmosphere come back after a 0.7.3 save");

            store.Apply(Save(state, state.Settings));
            using var kept = JsonDocument.Parse(File.ReadAllText(path));
            Check(!kept.RootElement.TryGetProperty("screenEdges", out _), "saving removes the retired table");
            Check(!store.Load().Settings.VisorModuleAtmosphere, "atmosphere still reads back off");
            using var savedSidecar = JsonDocument.Parse(File.ReadAllText(sidecar));
            Check(!savedSidecar.RootElement.TryGetProperty("visorScreenEdges", out _), "saving removes the retired sidecar field");

            var documents = Directory.GetFiles(Path.Combine(root, OverlayWorkspaceStore.V2Folder), "*.workspace.json");
            Check(documents.Length > 0 && documents.All(document =>
                !File.ReadAllText(document).Contains("visorModuleAtmosphere", StringComparison.Ordinal)),
                "the exact v2 document carries no atmosphere switch");

            var row = (OverlayDisplaySettings.Default with { VisorModuleAtmosphere = false }).Serialize();
            var fields = row.Split(',');
            Check(fields.Length == 99 && fields[98] == "0", "atmosphere is the only new CSV field (index 98)");
            Check(OverlayDisplaySettings.Parse(string.Join(',', fields.Take(98))).VisorModuleAtmosphere,
                "older rows default atmosphere to on");
            Check(OverlayDisplaySettings.Parse(row + ",1").Serialize() == row,
                "the P1b field at index 99 is ignored and omitted on reserialize");
        });

        // D231: an earlier settings file alone gives no automatic switch or notice.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var before = Files(root);
            var unqualified = V2(root, legacyNightShadow: false);
            var state = unqualified.Load();
            Check(Chose(state, OverlaySkin.Visor) && !state.NightShadowNotice, "unqualified earlier Night Shadow user keeps the visor");
            Check(Files(root).SequenceEqual(before), "unqualified read keeps the saved values");
            unqualified.Apply(Save(state, state.Settings with { Opacity = 0.7 }));
            Check(!File.Exists(V2File(root, OverlayWorkspaceStore.SwitchFile)), "unqualified save writes no migration marker");
        });

        // A qualified user of the earlier 夜影: switched once, the line once; a read writes nothing.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var before = Files(root);
            var state = V2(root).Load();
            Check(Chose(state, OverlaySkin.NightShadow) && state.NightShadowNotice, "the earlier 夜影 user gets the new 夜影 and the line");
            Check(Files(root).SequenceEqual(before), "a read writes nothing");
            Check(Chose(V2(root).Load(), OverlaySkin.NightShadow) && V2(root).Load().NightShadowNotice, "read again: the same");

            state = V2(root).Apply(Save(state, state.Settings with { Opacity = 0.7 }));
            Check(File.Exists(Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.SwitchFile)), "the next save stores the switch marker");
            Check(Chose(state, OverlaySkin.NightShadow) && state.NightShadowNotice, "a save keeps 夜影 and the pending line");

            V2(root).DismissNightShadowNotice();
            state = V2(root).Load();
            Check(Chose(state, OverlaySkin.NightShadow) && !state.NightShadowNotice, "closed: the line does not come back");

            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.Visor }));
            Check(Chose(V2(root).Load(), OverlaySkin.Visor) && !V2(root).Load().NightShadowNotice, "back to the visor: never switched again");
            Check(File.ReadAllText(Path.Combine(root, "overlay.settings")).Length > 0, "the earlier file is still there");
        });

        // R1 P1: renaming the switched preset, duplicating it or activating another one does not store its choice, so the
        // switch stays pending (no marker); only a write of that preset's final choice ends it.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var state = V2(root).Load();
            var switchedId = state.ActivePresetId;
            var marker = Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.SwitchFile);
            bool Done() => File.Exists(marker) && File.ReadAllText(marker).Contains("\"done\":true", StringComparison.Ordinal);
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.RenamePreset, PresetId: switchedId, Name: "Renamed"));
            Check(!Done() && Chose(V2(root).Load(), OverlaySkin.NightShadow), "a rename leaves the switch pending");
            state = V2(root).Load();
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.DuplicatePreset, Name: "Copy"));
            var copy = state.Presets.Single(p => p.Name == "Copy");
            Check(!Done(), "a duplicate leaves the switch pending");
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.ActivatePreset, PresetId: copy.Id));
            Check(!Done(), "activating another preset leaves the switch pending");
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.ActivatePreset, PresetId: switchedId));
            state = V2(root).Load();
            Check(Chose(state, OverlaySkin.NightShadow), "back on the switched preset: still 夜影");
            state = V2(root).Apply(Save(state, state.Settings with { Opacity = 0.9 }));
            Check(Done(), "saving that preset stores its choice and ends the switch");
            // R1 P3: deleting a preset removes its kept choice in the same write
            var kept = Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.AppearanceFile);
            Check(File.ReadAllText(kept).Contains(copy.Id, StringComparison.OrdinalIgnoreCase), "the copy's choice was kept");
            state = V2(root).Load();
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.DeletePreset, PresetId: copy.Id));
            Check(!File.ReadAllText(kept).Contains(copy.Id, StringComparison.OrdinalIgnoreCase), "deleting a preset removes its kept choice");
        });

        // R2 P1: activating another plain preset B (no kept choice) and saving it neither switches B nor ends A's switch.
        WithRoot(root =>
        {
            var (a, b) = SeedEarlierPresets(root);
            var state = V2(root).Load();
            Check(state.ActivePresetId == a && Chose(state, OverlaySkin.NightShadow), "A shows the pending switch");
            Check(state.Presets.Single(p => p.Id == b).Settings.EffectiveRequestedSkin == OverlaySkin.Visor,
                "B is already present and plain");
            Check(!File.Exists(V2File(root, OverlayWorkspaceStore.AppearanceFile)) &&
                !File.Exists(V2File(root, OverlayWorkspaceStore.SwitchFile)), "no kept choices or marker before activation");
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.ActivatePreset, PresetId: b));
            state = V2(root).Load();
            Check(Chose(state, OverlaySkin.Visor), "the other preset is not switched");
            Check(state.Presets.Single(p => p.Id == a).Settings.EffectiveRequestedSkin == OverlaySkin.NightShadow, "A still shows 夜影 while B is active");
            state = V2(root).Apply(Save(state, state.Settings with { Opacity = 0.65 }));
            state = V2(root).Apply(new(state.Revision, OverlayWorkspaceMutationKind.ActivatePreset, PresetId: a));
            state = V2(root).Load();
            Check(Chose(state, OverlaySkin.NightShadow) && state.NightShadowNotice, "back on A: still 夜影, line still due");
            state = V2(root).Apply(Save(state, state.Settings with { Opacity = 0.55 }));
            Check(Chose(V2(root).Load(), OverlaySkin.NightShadow), "saving A stores 夜影");
            Check(File.ReadAllText(Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.SwitchFile))
                .Contains("\"done\":true", StringComparison.Ordinal), "and ends the switch");
            state = V2(root).Load();
            state = V2(root).Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.Visor }));
            Check(Chose(V2(root).Load(), OverlaySkin.Visor), "then back to the visor stays the visor");
        });

        // R1 P2: the earlier file decides what a read shows, so a change to it is a new revision (a stale save is refused).
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var shown = V2(root).Load();
            EarlierUser(root, OverlaySkin.Visor);
            var now = V2(root).Load();
            Check(Chose(now, OverlaySkin.Visor) && now.Revision != shown.Revision, "a changed earlier file is a new revision");
            try
            {
                V2(root).Apply(Save(shown, shown.Settings));
                throw new Exception("a save from before the earlier file changed was accepted");
            }
            catch (OverlaySettingsException error) when (error.Code == "overlay.workspace_revision_conflict") { }
        });

        // R1 P2: closing the line is outside the settings revision: a save prepared before still goes through.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var state = V2(root).Load();
            V2(root).DismissNightShadowNotice();
            state = V2(root).Apply(Save(state, state.Settings with { Opacity = 0.75 }));
            Check(Chose(state, OverlaySkin.NightShadow) && !state.NightShadowNotice, "closing the line does not conflict with a save");
            // an empty marker counts as written, for reading and for writing alike
            var notice = Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.NoticeFile);
            File.WriteAllText(notice, "");
            Check(!V2(root).Load().NightShadowNotice, "an empty marker counts as closed");
        });

        // R1 P3: a damaged earlier row that only ends in NightShadow is not an earlier 夜影 user.
        WithRoot(root =>
        {
            Directory.CreateDirectory(root);
            File.WriteAllText(Path.Combine(root, "overlay.settings"), string.Join(',', Enumerable.Repeat("x", 43).Append("NightShadow")));
            var state = V2(root).Load();
            Check(Chose(state, OverlaySkin.Visor) && !state.NightShadowNotice, "a damaged earlier row is not switched");
        });

        // The marker lost (say, a copied folder): the kept choice still decides, and the line never repeats.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var state = V2(root).Load();
            V2(root).DismissNightShadowNotice();
            state = V2(root).Apply(Save(V2(root).Load(), V2(root).Load().Settings with { RequestedSkin = OverlaySkin.Visor }));
            File.Delete(Path.Combine(root, OverlayWorkspaceStore.V2Folder, OverlayWorkspaceStore.SwitchFile));
            state = V2(root).Load();
            Check(Chose(state, OverlaySkin.Visor) && !state.NightShadowNotice, "a choice made in this version is never switched");
        });

        // The line closed before any save: still 夜影 (the switch is shown until written), no line.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            V2(root).DismissNightShadowNotice();
            var state = V2(root).Load();
            Check(Chose(state, OverlaySkin.NightShadow) && !state.NightShadowNotice, "closed before a save: 夜影, no line");
        });

        // Dismissing a shown notice fixes A before 0.7.3 activates a different plain preset.
        WithRoot(root =>
        {
            var (a, b) = SeedEarlierPresets(root);
            var current = V2(root);
            var shown = current.Load();
            Check(shown.ActivePresetId == a && shown.NightShadowNotice && Chose(shown, OverlaySkin.NightShadow),
                "A shows the switch before dismissal");
            current.DismissNightShadowNotice();
            using var marker = JsonDocument.Parse(File.ReadAllText(V2File(root, OverlayWorkspaceStore.SwitchFile)));
            Check(marker.RootElement.GetProperty("presetId").GetString() == a && !marker.RootElement.GetProperty("done").GetBoolean(),
                "dismissal pins A and leaves the switch pending");
            Check(!File.Exists(V2File(root, OverlayWorkspaceStore.AppearanceFile)), "dismissal writes no kept choice");

            var legacy = LegacyV2(root);
            var old = legacy.Load();
            legacy.Apply(new(old.Revision, OverlayWorkspaceMutationKind.ActivatePreset, PresetId: b));
            var upgraded = V2(root).Load();
            Check(upgraded.ActivePresetId == b && Chose(upgraded, OverlaySkin.Visor) && !upgraded.NightShadowNotice,
                "B remains plain after re-upgrade and the notice stays dismissed");
            Check(upgraded.Presets.Single(p => p.Id == a).Settings.EffectiveRequestedSkin == OverlaySkin.NightShadow,
                "A still owns the pending switch after re-upgrade");
        });

        // Keep both tables through an old-version rewrite, beyond the former 16 KiB limit.
        WithRoot(root =>
        {
            var store = V2(root);
            var state = store.Load();
            var ids = Enumerable.Range(0, 299).Select(i => $"preset-{i:x32}").ToArray();
            var path = V2File(root, OverlayWorkspaceStore.AppearanceFile);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, JsonSerializer.Serialize(new
            {
                schemaVersion = 1,
                presets = ids.ToDictionary(id => id, _ => "Visor"),
                moduleAtmosphere = ids.ToDictionary(id => id, _ => true),
            }));
            File.WriteAllText(V2File(root, "overlay.presets"), InformationOverlayPresetCodec.SerializeManifest(
                new[] { new InformationOverlayPresetEntry(state.ActivePresetId, "Default") }
                    .Concat(ids.Select((id, i) => new InformationOverlayPresetEntry(id, $"Preset {i + 2}")))));
            Check(new FileInfo(path).Length > 16 * 1024, "fixture exceeds the former size limit");
            state = store.Load();
            store.Apply(Save(state, state.Settings with
            {
                RequestedSkin = OverlaySkin.NightShadow, VisorModuleAtmosphere = false,
            }));
            using var kept = JsonDocument.Parse(File.ReadAllText(path));
            Check(new[] { "presets", "moduleAtmosphere" }.All(key =>
                kept.RootElement.GetProperty(key).EnumerateObject().Count() == 300), "all 300 records are kept");

            var legacy = LegacyV2(root);
            var old = legacy.Load();
            SaveWith073Sidecar(root, old, old.Settings with
            {
                RequestedSkin = OverlaySkin.Visor,
            });
            var read = store.Load();
            Check(Chose(read, OverlaySkin.NightShadow) && !read.Settings.VisorModuleAtmosphere,
                "the kept appearance and atmosphere survive the old save with 300 records");
        });

        // Reclaim deleted and default records so a new choice survives a 0.7.3 rewrite at the size limit.
        WithRoot(root =>
        {
            var store = V2(root);
            var path = V2File(root, OverlayWorkspaceStore.AppearanceFile);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            const int maxBytes = 256 * 1024;
            var fixture = "{\"schemaVersion\":1,\"presets\":{\"#\":\"Visor\"},\"writtenAtUtc\":\"2026-11-25T00:00:00+00:00\"}";
            fixture = fixture.Replace("#", new string('x', maxBytes - fixture.Length + 1), StringComparison.Ordinal);
            File.WriteAllText(path, fixture);
            var state = store.Load();
            store.Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.NightShadow, VisorModuleAtmosphere = false }));
            var saved = store.Load();
            Check(Chose(saved, OverlaySkin.NightShadow) && !saved.Settings.VisorModuleAtmosphere, "normal settings save at the retention limit");
            Check(new FileInfo(path).Length < maxBytes, "compaction replaces the stale record");
            var old = LegacyV2(root).Load();
            SaveWith073Sidecar(root, old, old.Settings with { RequestedSkin = OverlaySkin.Visor });
            saved = store.Load();
            Check(Chose(saved, OverlaySkin.NightShadow) && !saved.Settings.VisorModuleAtmosphere,
                "near the limit, Night Shadow and atmosphere off survive a 0.7.3 save");
        });

        // A kept Visor choice is explicit and must still block legacy migration after compaction.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var store = V2(root, legacyNightShadow: false);
            var state = store.Load();
            var id = state.ActivePresetId;
            var path = V2File(root, OverlayWorkspaceStore.AppearanceFile);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var fixture = JsonSerializer.Serialize(new
            {
                schemaVersion = 1,
                presets = new Dictionary<string, string> { [id] = "Visor", ["#"] = "Visor" },
            });
            const int maxBytes = 256 * 1024;
            File.WriteAllText(path, fixture.Replace("#", new string('x', maxBytes - fixture.Length + 1), StringComparison.Ordinal));
            state = store.Load();
            store.Apply(Save(state, state.Settings with { RequestedSkin = OverlaySkin.Visor, Opacity = 0.7 }));
            using var kept = JsonDocument.Parse(File.ReadAllText(path));
            var choices = kept.RootElement.GetProperty("presets");
            Check(choices.EnumerateObject().Count() == 1 && choices.GetProperty(id).GetString() == "Visor",
                "compaction drops the deleted preset but keeps the live Visor choice");

            var qualified = V2(root).Load();
            Check(Chose(qualified, OverlaySkin.Visor) && !qualified.NightShadowNotice,
                "restored SCM qualification cannot migrate an explicit Visor choice");
        });

        // Never chose 夜影: nothing changes.
        foreach (var skin in new[] { OverlaySkin.Default, OverlaySkin.Verdict, OverlaySkin.Visor })
        WithRoot(root =>
        {
            EarlierUser(root, skin);
            var state = V2(root).Load();
            Check(Chose(state, OverlaySkin.Visor) && !state.NightShadowNotice, skin + ": not switched, no line");
        });

        // The earlier file missing, unreadable or damaged: not an earlier 夜影 user; never an error or a stall (调度 11-24).
        foreach (var (name, write) in new (string, Action<string>)[]
        {
            ("missing", _ => { }),
            ("empty", path => File.WriteAllText(path, "")),
            ("garbage", path => File.WriteAllText(path, "NightShadow,\u0000,{not csv")),
            ("oversized", path => File.WriteAllText(path, new string('x', 70 * 1024))),
            ("a folder", path => Directory.CreateDirectory(path)),
        })
        WithRoot(root =>
        {
            Directory.CreateDirectory(root);
            write(Path.Combine(root, "overlay.settings"));
            var state = V2(root).Load();
            Check(Chose(state, OverlaySkin.Visor) && !state.NightShadowNotice, name + " earlier file: not switched, no line");
            state = V2(root).Apply(Save(state, state.Settings with { Opacity = 0.8 }));
            Check(Chose(state, OverlaySkin.Visor), name + " earlier file: a save works and switches nothing");
        });

        // The earlier storage itself (what 0.7.2.1 reads) is never switched and keeps no extra file.
        WithRoot(root =>
        {
            EarlierUser(root, OverlaySkin.NightShadow);
            var state = new OverlayWorkspaceStore(root).Load();
            Check(state.Settings.Skin == OverlaySkin.NightShadow && !state.NightShadowNotice, "the earlier storage is left alone");
            Check(Directory.GetFiles(root).Length == 1, "and writes nothing");
        });
        Console.WriteLine("PASS 0.7.4 W5 visor appearance storage: 夜影 kept through a 0.7.3 save, earlier 夜影 switched once, line once");
        return Task.CompletedTask;
    }

    private static (string A, string B) SeedEarlierPresets(string root)
    {
        var legacy = LegacyV2(root);
        var state = legacy.Load();
        var a = state.ActivePresetId;
        state = legacy.Apply(Save(state, state.Settings with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor }));
        state = legacy.Apply(new(state.Revision, OverlayWorkspaceMutationKind.CreatePreset, Name: "B"));
        var b = state.ActivePresetId;
        state = legacy.Apply(Save(state, state.Settings with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor }));
        legacy.Apply(new(state.Revision, OverlayWorkspaceMutationKind.ActivatePreset, PresetId: a));
        EarlierUser(root, OverlaySkin.NightShadow);
        return (a, b);
    }

    private static void CheckVerdictMigrationAndRollback()
    {
        OverlayWorkspaceStore Qualified(string root) => new(root, enableSourcePresets: true,
            overlayFolder: OverlayWorkspaceStore.V2Folder, hasLegacyVerdict: () => true);

        WithRoot(root =>
        {
            var fresh = Qualified(root).Load();
            Check(!fresh.VerdictNotice && Chose(fresh, OverlaySkin.Visor), "a new user stays on the visor");
            EarlierUser(root, OverlaySkin.Verdict);
            var unqualified = V2(root).Load();
            Check(!unqualified.VerdictNotice && Chose(unqualified, OverlaySkin.Visor),
                "legacy Verdict requires SCM qualification");

            var store = Qualified(root);
            var migrated = store.Load();
            Check(migrated.VerdictNotice && !migrated.NightShadowNotice && Chose(migrated, OverlaySkin.Verdict),
                "qualified legacy Verdict migrates with its own notice");
            store.DismissVerdictNotice();
            var saved = store.Apply(Save(migrated, migrated.Settings));
            Check(Chose(saved, OverlaySkin.Verdict) && !saved.VerdictNotice, "saved Verdict keeps its acknowledged notice");
            Check(File.ReadAllText(V2File(root, OverlayWorkspaceStore.AppearanceFile)).Contains("\"Verdict\"", StringComparison.Ordinal),
                "sidecar keeps Verdict");

            var old = LegacyV2(root).Load();
            SaveWith073Sidecar(root, old, old.Settings with { RequestedSkin = OverlaySkin.Visor, Opacity = 0.6 });
            var restored = Qualified(root).Load();
            Check(Chose(restored, OverlaySkin.Verdict) && !restored.VerdictNotice &&
                Math.Abs(restored.Settings.Opacity - 0.6) < 0.001,
                "a 0.7.3 save retains Verdict and the changed opacity");

            var visor = store.Apply(Save(restored, restored.Settings with { RequestedSkin = OverlaySkin.Visor }));
            Check(Chose(visor, OverlaySkin.Visor) && Chose(Qualified(root).Load(), OverlaySkin.Visor),
                "switching back to the visor stays on the visor");
            store.Apply(Save(visor, visor.Settings with { RequestedSkin = OverlaySkin.NightShadow }));
            Check(Chose(Qualified(root).Load(), OverlaySkin.NightShadow), "a later Night Shadow choice wins");
        });
        WithRoot(root =>
        {
            var old = LegacyV2(root);
            var state = old.Load();
            state = old.Apply(Save(state, state.Settings with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor }));
            SaveWith073Sidecar(root, state, state.Settings with { Skin = OverlaySkin.Verdict, RequestedSkin = OverlaySkin.Verdict });

            var store = Qualified(root);
            var migrated = store.Load();
            Check(Chose(migrated, OverlaySkin.Verdict) && migrated.VerdictNotice, "a stored legacy Verdict preset migrates too");
            var next = store.Apply(Save(migrated, migrated.Settings with { RequestedSkin = OverlaySkin.NightShadow }));
            Check(Chose(next, OverlaySkin.NightShadow) && Chose(Qualified(root).Load(), OverlaySkin.NightShadow),
                "an explicit Night Shadow choice supersedes the migrated Verdict");
        });
        WithRoot(root =>
        {
            var (activeId, inactiveId) = SeedEarlierPresets(root);
            EarlierUser(root, OverlaySkin.Verdict);
            var old = LegacyV2(root).Load();
            Check(old.ActivePresetId == activeId && Chose(old, OverlaySkin.Visor), "legacy active preset starts as plain visor");
            SaveWith073Sidecar(root, old with { ActivePresetId = inactiveId },
                old.Settings with { Skin = OverlaySkin.Verdict, RequestedSkin = OverlaySkin.Verdict });

            var store = Qualified(root);
            var current = store.Load();
            Check(current.ActivePresetId == activeId && Chose(current, OverlaySkin.Verdict) && current.VerdictNotice,
                "an inactive legacy Verdict does not consume the shared migration for the active visor");
            var inactive = current.Presets.Single(preset => preset.Id == inactiveId).Settings;
            Check(inactive.Skin == OverlaySkin.Visor && inactive.EffectiveRequestedSkin == OverlaySkin.Verdict,
                "the inactive legacy preset is also converted");

            current = store.Apply(Save(current, current.Settings with { Opacity = 0.6 }));
            using var kept = JsonDocument.Parse(File.ReadAllText(V2File(root, OverlayWorkspaceStore.AppearanceFile)));
            Check(kept.RootElement.GetProperty("presets").GetProperty(activeId).GetString() == "Verdict",
                "saving only opacity keeps the migrated selection");
            store.Apply(new(current.Revision, OverlayWorkspaceMutationKind.DeletePreset, PresetId: inactiveId));
            var restored = Qualified(root).Load();
            Check(Chose(restored, OverlaySkin.Verdict) && Math.Abs(restored.Settings.Opacity - 0.6) < 0.001,
                "deleting the other preset leaves the active appearance and opacity intact");
        });
        Console.WriteLine("PASS Verdict migration, independent notice, explicit choice, and 0.7.3 rollback sidecar");
    }

    private static string V2File(string root, string name) => Path.Combine(root, OverlayWorkspaceStore.V2Folder, name);

    private static void CheckNightfallRollback() => WithRoot(root =>
    {
        var store = V2(root);
        var state = store.Load();
        Check(state.Settings.AppearanceOptions.Nightfall == NightfallVisorOptions.Default, "Nightfall defaults on old presets");
        var options = OverlayAppearanceOptions.Parse(
            """{"schemaVersion":1,"profiles":{"visor-nightfall-signal":{"version":1,"values":{"lettering":"夜幕之声测试甲乙","hologram":"Below","lightbox":"Lettering","audioSource":"Game","beatSource":"Snare","sensitivity":"High","titleBeat":"Shake"}}}}""");
        var originalColumns = state.Settings.Serialize().Split(',').Length;
        var chosen = state.Settings with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.NightfallSignal };
        state = store.Apply(Save(state, chosen) with { AppearanceOptions = options });
        var expected = new NightfallVisorOptions(NightfallHologram.Below, NightfallLightbox.Lettering,
            "夜幕之声测试", NightfallBeatSource.Snare, NightfallBeatSensitivity.High,
            NightfallTitleBeat.Shake, NightfallAudioSource.Game);
        Check(Chose(state, OverlaySkin.NightfallSignal) && state.Settings.AppearanceOptions.Nightfall == expected, "save all seven options");
        var file = V2File(root, $"overlay.{state.ActivePresetId}.appearance.json");
        var stored = OverlayAppearanceOptions.Parse(File.ReadAllText(file));
        Check(stored.Profile(NightfallVisorOptions.ProfileId)!.Value.GetProperty("values").GetProperty("lettering").GetString()
            == expected.Lettering, "store the truncated text on disk");
        Check(state.Settings.Serialize().Split(',').Length == originalColumns, "no new CSV fields");
        Check(!File.ReadAllText(V2File(root, $"overlay.{state.ActivePresetId}.visor.json")).Contains("lettering"),
            "the compatible visor sidecar contains the appearance choice only");

        var old = LegacyV2(root).Load();
        SaveWith073Sidecar(root, old, old.Settings with { RequestedSkin = OverlaySkin.Visor, Opacity = 0.6 });
        state = V2(root).Load();
        Check(Chose(state, OverlaySkin.NightfallSignal) && state.Settings.Opacity == 0.6 &&
            state.Settings.AppearanceOptions.Nightfall == expected, "0.7.3 save keeps Nightfall choices and its settings");
    });

    // The old client uses the v2 files but has no 0.7.4 retention or switch logic.
    private static OverlayWorkspaceStore LegacyV2(string root) =>
        new(Path.Combine(root, OverlayWorkspaceStore.V2Folder), enableSourcePresets: true);

    // Matches integration/0.7.3 OverlayPresetDocument.SerializeVisor, including the document hash.
    private static void SaveWith073Sidecar(string root, OverlayWorkspaceReadResult state, OverlayDisplaySettings settings)
    {
        var id = state.ActivePresetId;
        var documentPath = V2File(root, $"overlay.{id}.workspace.json");
        var document = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(documentPath))!.AsObject();
        document["settings"]!["opacity"] = settings.Opacity;
        var payload = document.ToJsonString();
        File.WriteAllText(documentPath, payload);
        File.WriteAllText(V2File(root, $"overlay.{id}.visor.json"), JsonSerializer.Serialize(new
        {
            schemaVersion = 1,
            document = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(payload))).ToLowerInvariant(),
            skin = settings.Skin.ToString(),
            requestedSkin = settings.RequestedSkin.ToString(),
            visorSize = settings.VisorSize.ToString(),
            visorHolidayGold = settings.VisorHolidayGold,
            visorBadgeX = OverlayDisplaySettings.NormalizeVisorBadge(settings.VisorBadgeX),
            visorBadgeY = OverlayDisplaySettings.NormalizeVisorBadge(settings.VisorBadgeY)
        }));
    }

    private static bool Chose(OverlayWorkspaceReadResult state, OverlaySkin skin) =>
        state.Settings.Skin == OverlaySkin.Visor && state.Settings.EffectiveRequestedSkin == skin;

    private static OverlayWorkspaceStore V2(string root, bool legacyNightShadow = true) =>
        new(root, enableSourcePresets: true, overlayFolder: OverlayWorkspaceStore.V2Folder, hasLegacyNightShadow: () => legacyNightShadow);

    private static OverlayWorkspaceMutation Save(OverlayWorkspaceReadResult state, OverlayDisplaySettings settings) =>
        new(state.Revision, OverlayWorkspaceMutationKind.SaveActive, Settings: settings,
            Layout: state.Layout, RenderMode: state.RenderMode, Hotkey: state.Hotkey);

    private static void EarlierUser(string root, OverlaySkin skin)
    {
        Directory.CreateDirectory(root);
        File.WriteAllText(Path.Combine(root, "overlay.settings"),
            (OverlayDisplaySettings.Default with { Skin = skin, RequestedSkin = skin }).Serialize());
    }

    private static string[] Files(string root) =>
        [.. Directory.GetFiles(root, "*", SearchOption.AllDirectories).Select(path => path + "|" + File.ReadAllText(path)).Order(StringComparer.Ordinal)];

    private static void WithRoot(Action<string> body)
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-visor-appearance-" + Guid.NewGuid().ToString("N"));
        try { body(root); }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }
}
