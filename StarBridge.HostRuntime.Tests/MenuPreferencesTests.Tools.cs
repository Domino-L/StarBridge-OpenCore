using System.Text.Json;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class MenuPreferencesTests
{
    private static async Task VerifyToolPreferencesCompatibility()
    {
        var root = Path.Combine(Path.GetTempPath(), "StarBridge-menu-tools-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var path = Path.Combine(root, "menu-preferences.v1.json");
            var store = new MenuPreferencesStore(root);
            string[] legacyOrder = ["browser", "hud", "organizations", "friends", "comms", "rooms",
                "screenshot", "image", "execHangar", "marketplace", "officialFleet"];
            string[] extra = ["newTool", "otherTool", "nextTool", "extraTool"];
            var oldSettings = JsonSerializer.SerializeToElement(new
            {
                showClock = false, showContext = true, dimming = .5, restoreDesktop = true,
                toolbar = new { order = legacyOrder, hidden = new[] { "friends" }, density = "standard", labels = "auto" }
            });
            var oldLayout = JsonSerializer.SerializeToElement(new
            {
                version = 1, panels = new[] { new { id = "settings", bounds = new[] { 1, 2, 820, 560 } } },
                open = new[] { "settings" }
            });
            File.WriteAllText(path, JsonSerializer.Serialize(
                new MenuPreferences073Fixture.Snapshot(7, oldLayout, oldSettings), BridgeProtocol.JsonOptions));
            var old = store.Read();
            Require(old.Revision == 7 && old.Layout.GetRawText() == oldLayout.GetRawText() &&
                old.Settings.GetRawText() == oldSettings.GetRawText() && old.Tools is null, "reads an unchanged 0.7.3 file");

            var additions = JsonSerializer.SerializeToElement(new
            {
                version = 1,
                order = extra.Concat(legacyOrder),
                hidden = new[] { "friends", extra[0] },
                panels = new[] { new { id = extra[0], bounds = new[] { 3, 4, 600, 400 } } },
                panelPositions = new[] { 0 },
                open = new[] { extra[0] },
                openPositions = new[] { 0 }
            });
            var saved = store.Save(7, old.Layout, old.Settings, additions);
            var downgraded = new MenuPreferences073Fixture(root).Read();
            Require(downgraded.Revision == 8 && downgraded.Settings.GetRawText() == oldSettings.GetRawText() &&
                downgraded.Layout.GetRawText() == oldLayout.GetRawText(), "0.7.3 reads projected toolbar and layout");
            var readback = new MenuPreferencesStore(root).Read();
            var savedTools = readback.Tools ?? throw new Exception("missing tools");
            Require(savedTools.GetProperty("order").EnumerateArray().Take(4).Select(id => id.GetString()).SequenceEqual(extra) &&
                savedTools.GetProperty("hidden")[1].GetString() == extra[0] &&
                savedTools.GetProperty("panels")[0].GetProperty("id").GetString() == extra[0] &&
                savedTools.GetProperty("open")[0].GetString() == extra[0] &&
                savedTools.GetProperty("openPositions")[0].GetInt32() == 0, "four unknown tools survive storage");
            saved = store.Save(readback.Revision, readback.Layout, readback.Settings, readback.Tools);
            Require(saved.Tools?.GetRawText() == savedTools.GetRawText(), "unknown tools survive a second save");
            store.SaveHotkey(saved.Revision, new());
            Require(store.Read().Tools?.GetRawText() == savedTools.GetRawText(), "hotkey save keeps unknown tools");

            foreach (var invalid in new[]
            {
                new[] { "Bad", "screenshot" }, new[] { "good", "good" },
                new[] { "bad\n" }, new[] { new string('a', 33) },
                Enumerable.Range(0, 65).Select(i => "tool" + i).ToArray()
            })
            {
                var revision = store.Read().Revision;
                try
                {
                    store.Save(revision, oldLayout, oldSettings, JsonSerializer.SerializeToElement(new { version = 1, order = invalid }));
                    throw new Exception("invalid ids accepted");
                }
                catch (ArgumentException) { }
                Require(store.Read().Revision == revision, "invalid tools preserve the previous revision");
            }

            var partial = store.Save(store.Read().Revision, oldLayout, oldSettings,
                JsonSerializer.SerializeToElement(new { version = 1, order = new[] { extra[0], "hud" } }));
            Require(partial.Tools?.GetProperty("order")[0].GetString() == extra[0] &&
                partial.Settings.GetProperty("toolbar").GetProperty("order")[0].GetString() == "hud" &&
                partial.Settings.GetProperty("toolbar").GetProperty("hidden")[0].GetString() == "friends",
                "partial tools order takes priority and omitted hidden falls back");
            using var dispatcher = new ApplicationPreferencesBridgeDispatcher(root, () => 5);
            var write = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                "applicationPreferences.menu.update", "menu-tools-write", 5,
                new { schemaVersion = 1, expectedRevision = partial.Revision, layout = oldLayout, settings = oldSettings, tools = additions }));
            Require(write.Response.Status == "ok" &&
                write.Response.Payload.GetProperty("tools").GetProperty("order")[0].GetString() == extra[0],
                "bridge update accepts and returns tools");
            var read = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                "applicationPreferences.menu.get", "menu-tools-read", 5, new { schemaVersion = 1 }));
            Require(read.Response.Status == "ok" &&
                read.Response.Payload.GetProperty("tools").GetRawText() == write.Response.Payload.GetProperty("tools").GetRawText(),
                "bridge get returns the saved tools");
            // D402: a read-only website root for SCM favourites, one of two roots.
            Require(read.Response.Payload.GetProperty("scmWebsiteRoot").GetString() is
                    "https://flowcld.xyz/" or "https://scm.flowcld.com/",
                "bridge get reports the region's SCM website root");
            Console.WriteLine("PASS menu tool preferences 0.7.3 compatibility, round-trip and validation");

            var unknown = Enumerable.Range(0, 54).Select(i => "futureTool" + i).ToArray();
            var oversized = WithToolbar(oldSettings, unknown, []);
            File.WriteAllText(path, JsonSerializer.Serialize(new MenuPreferencesStore.Snapshot(20, oldLayout, oversized),
                BridgeProtocol.JsonOptions));
            var capped = store.Read();
            Require(capped.Revision == 20, "reads an oversized merged order without resetting preferences");
            var hotkey = store.SaveHotkey(capped.Revision, new());
            var cappedOrder = unknown.Take(53).Concat(new[] { "hud", "organizations", "friends", "comms", "rooms",
                "screenshot", "image", "browser", "execHangar", "marketplace", "officialFleet" });
            Require(hotkey.Revision == 21 && ToolbarOrder(store.Read().Tools!.Value).SequenceEqual(cappedOrder),
                "hotkey-only save caps merged order by removing trailing unknown ids");
            Require(ToolbarOrder(capped.Tools!.Value).SequenceEqual(cappedOrder), "host read applies the same cap as save");

            var mixed = store.Save(hotkey.Revision, oldLayout, WithToolbar(oldSettings, ["browser", unknown[^1]], []),
                JsonSerializer.SerializeToElement(new { version = 1, order = unknown.Take(53) }));
            Require(ToolbarOrder(mixed.Tools!.Value).SequenceEqual(unknown.Take(53)
                .Concat(new[] { "browser" }).Concat(cappedOrder.Skip(53).Where(id => id != "browser"))),
                "cap applies after merging the tools order and legacy order");
            Console.WriteLine("PASS menu tool order cap on read and hotkey-only save");

            var geometries = legacyOrder.Take(10).Select((id, index) => new { id, bounds = new[] { index, 2, 820, 560 } }).ToArray();
            var tenPanels = JsonSerializer.SerializeToElement(new { version = 1, panels = geometries, open = new[] { "friends" } });
            var beforeDowngrade = store.Save(mixed.Revision, tenPanels, oldSettings, additions);
            Require(beforeDowngrade.Tools!.Value.GetProperty("panels").GetArrayLength() == 2 &&
                beforeDowngrade.Tools.Value.GetProperty("open")[0].GetString() == extra[0], "new save includes both extension geometries and unknown open state");
            var legacyStore = new MenuPreferences073Fixture(root);
            var legacyRead = legacyStore.Read();
            Require(legacyRead.Revision == beforeDowngrade.Revision &&
                ToolbarOrder(legacyRead.Settings.GetProperty("toolbar")).SequenceEqual(legacyOrder), "old reader loads new projection");
            var editedOrder = new[] { "image" }.Concat(legacyOrder.Where(id => id != "image")).ToArray();
            var edited = legacyRead with { Revision = legacyRead.Revision + 1, Settings = WithToolbar(legacyRead.Settings, editedOrder, ["browser"]) };
            MenuPreferences073Fixture.Validate(edited.Layout, edited.Settings);
            File.WriteAllText(path, JsonSerializer.Serialize(edited, BridgeProtocol.JsonOptions));
            var reopened = store.Read();
            Require(reopened.Revision == edited.Revision && ToolbarOrder(reopened.Settings.GetProperty("toolbar")).SequenceEqual(editedOrder) &&
                reopened.Settings.GetProperty("toolbar").GetProperty("hidden")[0].GetString() == "browser", "old reorder and hide win on upgrade");
            Require(reopened.Tools is null && reopened.Layout.GetProperty("panels").GetRawText() ==
                JsonSerializer.Serialize(geometries.Take(9)) && reopened.Layout.GetProperty("open").GetRawText() == "[\"friends\"]",
                "old save retains nine geometries and drops the tenth geometry and unknown tools");
            Console.WriteLine("PASS menu tool preferences legacy edit and resave round-trip");

            // D378: the toolbar position is not in the 0.7.3 toolbar shape.
            var top = store.Save(store.Read().Revision, oldLayout, oldSettings,
                JsonSerializer.SerializeToElement(new { version = 1, toolbarPosition = "top" }));
            Require(top.Tools?.GetProperty("toolbarPosition").GetString() == "top" &&
                !top.Settings.GetProperty("toolbar").TryGetProperty("position", out _),
                "toolbar position travels in tools, never in the legacy toolbar");
            var legacyTop = new MenuPreferences073Fixture(root).Read();
            Require(legacyTop.Revision == top.Revision &&
                legacyTop.Settings.GetRawText() == top.Settings.GetRawText(), "0.7.3 reads a file with a top toolbar");
            var resaved = store.Save(top.Revision, top.Layout, top.Settings, top.Tools);
            Require(resaved.Tools?.GetProperty("toolbarPosition").GetString() == "top", "toolbar position survives a resave");
            store.SaveHotkey(resaved.Revision, new());
            Require(store.Read().Tools?.GetProperty("toolbarPosition").GetString() == "top", "hotkey save keeps the toolbar position");
            var bottom = store.Save(store.Read().Revision, oldLayout, oldSettings,
                JsonSerializer.SerializeToElement(new { version = 1, toolbarPosition = "bottom" }));
            Require(bottom.Tools is null || !bottom.Tools.Value.TryGetProperty("toolbarPosition", out _),
                "a bottom toolbar writes nothing extra");
            foreach (var invalid in new object[] { "left", 1, "TOP" })
            {
                var revision = store.Read().Revision;
                try
                {
                    store.Save(revision, oldLayout, oldSettings,
                        JsonSerializer.SerializeToElement(new { version = 1, toolbarPosition = invalid }));
                    throw new Exception("invalid toolbar position accepted");
                }
                catch (ArgumentException) { }
                Require(store.Read().Revision == revision, "invalid toolbar position keeps the previous revision");
            }
            Console.WriteLine("PASS menu toolbar position travels in tools (D378)");

            // D344: favourites are not in the 0.7.3 settings shape either.
            var favorites = new[] { new { title = "Wiki", url = "https://wiki.example/" } };
            var withFavorites = store.Save(store.Read().Revision, oldLayout, oldSettings,
                JsonSerializer.SerializeToElement(new { version = 1, browserFavorites = favorites }));
            Require(withFavorites.Tools?.GetProperty("browserFavorites")[0].GetProperty("url").GetString() == "https://wiki.example/" &&
                !withFavorites.Settings.TryGetProperty("browserFavorites", out _),
                "favourites travel in tools, never in the legacy settings");
            var legacyFavorites = new MenuPreferences073Fixture(root).Read();
            Require(legacyFavorites.Revision == withFavorites.Revision &&
                legacyFavorites.Settings.GetRawText() == withFavorites.Settings.GetRawText(), "0.7.3 reads a file with favourites");
            store.SaveHotkey(withFavorites.Revision, new());
            Require(store.Read().Tools?.GetProperty("browserFavorites").GetArrayLength() == 1, "hotkey save keeps favourites");
            foreach (var invalid in new object[]
            {
                new[] { new { title = "x", url = "file:///C:/private" } },
                new[] { new { title = "x", url = "https://user:pw@example.com/" } },
                new[] { new { title = "", url = "https://a.example/" } },
                new[] { new { title = "x", url = "https://a.example/" }, new { title = "y", url = "https://a.example/" } },
                Enumerable.Range(0, 13).Select(i => new { title = "t" + i, url = "https://e" + i + ".example/" }).ToArray(),
            })
            {
                var revision = store.Read().Revision;
                try
                {
                    store.Save(revision, oldLayout, oldSettings,
                        JsonSerializer.SerializeToElement(new { version = 1, browserFavorites = invalid }));
                    throw new Exception("invalid favourites accepted");
                }
                catch (ArgumentException) { }
                Require(store.Read().Revision == revision, "invalid favourites keep the previous revision");
            }
            Console.WriteLine("PASS menu browser favourites travel in tools (D344)");
        }
        finally { Directory.Delete(root, true); }
    }

    private static IEnumerable<string?> ToolbarOrder(JsonElement toolbar) =>
        toolbar.GetProperty("order").EnumerateArray().Select(id => id.GetString());

    private static JsonElement WithToolbar(JsonElement settings, string[] order, string[] hidden) =>
        JsonSerializer.SerializeToElement(new
        {
            showClock = settings.GetProperty("showClock"), showContext = settings.GetProperty("showContext"),
            dimming = settings.GetProperty("dimming"), restoreDesktop = settings.GetProperty("restoreDesktop"),
            toolbar = new { order, hidden, density = "standard", labels = "auto" }
        });
}
