using System.Text.Json;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

// D346 option A: the default-browser window choice lives in its own device file
// so the strict 0.7.3 menu settings reader never sees a new field.
internal static class MenuExternalBrowserTests
{
    internal static async Task Verify()
    {
        var root = Path.Combine(Path.GetTempPath(), "StarBridge-menu-external-browser-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        void Require(bool value, string label) { if (!value) throw new Exception(label); }
        var path = Path.Combine(root, MenuExternalBrowserStore.FileName);
        JsonElement Json(string text) => JsonDocument.Parse(text).RootElement.Clone();
        try
        {
            var store = new MenuExternalBrowserStore(root);
            Require(store.Read() == MenuExternalBrowserStore.Default && !File.Exists(path), "missing file reads unset without creating it");

            foreach (var corrupt in new[] {
                "{", "[]", "{\"schemaVersion\":2,\"mode\":\"external\"}", "{\"schemaVersion\":1,\"mode\":\"edge\"}",
                "{\"schemaVersion\":1,\"mode\":\"external\",\"mode\":\"builtin\"}",
                "{\"schemaVersion\":1,\"fallbackNoticeShown\":\"yes\"}",
                "{\"schemaVersion\":1,\"bounds\":{\"x\":0,\"y\":0,\"width\":100,\"height\":600}}",
                "{\"schemaVersion\":1,\"bounds\":{\"x\":0,\"y\":0,\"width\":800,\"height\":600,\"z\":1}}",
                "{\"schemaVersion\":1,\"bounds\":{\"x\":40000,\"y\":0,\"width\":800,\"height\":600}}",
                "{\"schemaVersion\":1,\"bounds\":{\"x\":0.5,\"y\":0,\"width\":800,\"height\":600}}",
                new string(' ', 9000) })
            {
                File.WriteAllText(path, corrupt);
                Require(store.Read() == MenuExternalBrowserStore.Default, "bad file reads default: " + corrupt.Trim());
                Require(File.ReadAllText(path) == corrupt, "reading a bad file never rewrites it");
            }
            File.Delete(path);

            var bounds = Json("{\"x\":-1200,\"y\":40,\"width\":820,\"height\":600}");
            var saved = store.Update(Json("{\"mode\":\"external\",\"bounds\":" + bounds.GetRawText() + "}"));
            Require(saved == new MenuExternalBrowserStore.Snapshot("external", false, new(-1200, 40, 820, 600)) &&
                new MenuExternalBrowserStore(root).Read() == saved, "write then read back");
            saved = store.Update(Json("{\"fallbackNoticeShown\":true}"));
            Require(saved.Mode == "external" && saved.FallbackNoticeShown && saved.WindowBounds is not null, "partial patch keeps other fields");
            saved = store.Update(Json("{\"bounds\":null}"));
            Require(saved.WindowBounds is null && saved.FallbackNoticeShown, "bounds can be cleared");

            var before = File.ReadAllText(path);
            foreach (var invalid in new[] {
                "{}", "[]", "{\"mode\":\"firefox\"}", "{\"mode\":null}", "{\"fallbackNoticeShown\":1}",
                "{\"bounds\":{\"x\":0,\"y\":0,\"width\":800}}", "{\"bounds\":{\"x\":0,\"y\":0,\"width\":800,\"height\":20000}}",
                "{\"url\":\"https://example.com\"}", "{\"mode\":\"builtin\",\"mode\":\"external\"}" })
            {
                try { store.Update(Json(invalid)); throw new Exception("accepted invalid patch " + invalid); }
                catch (ApplicationPreferencesException error) when (error.Code == "menuExternalBrowser.invalid") { }
                Require(File.ReadAllText(path) == before, "rejected patch leaves file unchanged");
            }

            // A corrupt file is replaced; a newer version's file or one that
            // cannot be read right now is never overwritten with defaults.
            File.WriteAllText(path, "{");
            Require(store.Update(Json("{\"mode\":\"builtin\"}")).Mode == "builtin" && store.Read().Mode == "builtin", "corrupt file is replaced by a valid save");
            const string newer = "{\"schemaVersion\":2,\"mode\":\"external\",\"profiles\":[\"a\"]}";
            File.WriteAllText(path, newer);
            Require(store.Read() == MenuExternalBrowserStore.Default, "newer file reads default");
            try { store.Update(Json("{\"mode\":\"builtin\"}")); throw new Exception("overwrote a newer file"); }
            catch (ApplicationPreferencesException error) when (error.Code == "menuExternalBrowser.newer_file" && !error.Retryable) { }
            Require(File.ReadAllText(path) == newer, "newer file kept");
            try { store.ReadStrict(); throw new Exception("strict read accepted a newer file"); }
            catch (ApplicationPreferencesException error) when (error.Code == "menuExternalBrowser.newer_file") { }
            using (var newerBridge = new ApplicationPreferencesBridgeDispatcher(root, () => 3))
            {
                var reply = (await newerBridge.DispatchAsync(BridgeEnvelope.Request("applicationPreferences.menu.externalBrowser.get", "newer", 3, new { schemaVersion = 1 }))).Response;
                Require(reply.Status != "ok" && reply.Error?.Code == "menuExternalBrowser.newer_file", "bridge read reports a newer file instead of unset");
            }
            File.WriteAllText(path, "{\"schemaVersion\":1,\"mode\":\"external\"}");
            using (new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.None))
            {
                Require(store.Read() == MenuExternalBrowserStore.Default, "busy file reads default");
                try { store.ReadStrict(); throw new Exception("strict read accepted a busy file"); }
                catch (ApplicationPreferencesException error) when (error.Code == "menuExternalBrowser.unavailable" && error.Retryable) { }
                try { store.Update(Json("{\"bounds\":null}")); throw new Exception("overwrote a busy file"); }
                catch (ApplicationPreferencesException error) when (error.Code == "menuExternalBrowser.unavailable" && error.Retryable) { }
            }
            Require(store.Read().Mode == "external", "busy file keeps the saved choice");
            // Preserved non-ASCII text is written unescaped and stays readable.
            File.WriteAllText(path, "{\"schemaVersion\":1,\"mode\":\"builtin\",\"note\":\"" + new string('星', 2000) + "\"}");
            store.Update(Json("{\"fallbackNoticeShown\":true}"));
            Require(new FileInfo(path).Length <= 8192 && store.Read() == new MenuExternalBrowserStore.Snapshot("builtin", true) &&
                File.ReadAllText(path).Contains(new string('星', 2000)), "preserved text keeps its size");

            // A later version may add fields; this version keeps them untouched.
            File.WriteAllText(path, "{\"schemaVersion\":1,\"mode\":\"builtin\",\"futureBrowser\":{\"id\":\"brave\",\"order\":[1,2]},\"futureFlag\":true}");
            Require(store.Read() == new MenuExternalBrowserStore.Snapshot("builtin"), "unknown fields ignored on read");
            store.Update(Json("{\"mode\":\"external\"}"));
            using (var document = JsonDocument.Parse(File.ReadAllText(path)))
            {
                var value = document.RootElement;
                Require(value.GetProperty("mode").GetString() == "external" &&
                    value.GetProperty("futureBrowser").GetRawText() == "{\"id\":\"brave\",\"order\":[1,2]}" &&
                    value.GetProperty("futureFlag").GetBoolean(), "unknown fields survive a write");
            }

            // 0.7.3 compatibility: the menu settings file is never touched.
            var menuPath = Path.Combine(root, "menu-preferences.v1.json");
            var menu = new MenuPreferencesStore(root);
            var current = menu.Read();
            menu.Save(current.Revision, current.Layout, current.Settings, null);
            var menuBytes = File.ReadAllBytes(menuPath);
            var legacyBefore = new MenuPreferences073Fixture(root).Read();
            using (var dispatcher = new ApplicationPreferencesBridgeDispatcher(root, () => 3))
            {
                var update = await dispatcher.DispatchAsync(BridgeEnvelope.Request("applicationPreferences.menu.externalBrowser.update", "write", 3,
                    new { schemaVersion = 1, patch = new { mode = "builtin", fallbackNoticeShown = false, bounds = new { x = 10, y = 20, width = 900, height = 640 } } }));
                Require(update.Response.Status == "ok" && update.Response.Payload.GetProperty("mode").GetString() == "builtin" &&
                    update.Response.Payload.GetProperty("bounds").GetProperty("width").GetInt32() == 900, "signed-out update through bridge");
                var read = await dispatcher.DispatchAsync(BridgeEnvelope.Request("applicationPreferences.menu.externalBrowser.get", "read", 3, new { schemaVersion = 1 }));
                Require(read.Response.Status == "ok" && read.Response.Payload.GetProperty("mode").GetString() == "builtin" &&
                    read.Response.Payload.EnumerateObject().Select(p => p.Name).Order().SequenceEqual(new[] { "bounds", "fallbackNoticeShown", "mode", "schemaVersion" }),
                    "signed-out read returns a stable four-field reply");
                var cleared = await dispatcher.DispatchAsync(BridgeEnvelope.Request("applicationPreferences.menu.externalBrowser.update", "clear", 3,
                    new { schemaVersion = 1, patch = new Dictionary<string, object?> { ["bounds"] = null } }));
                Require(cleared.Response.Status == "ok" && cleared.Response.Payload.GetProperty("bounds").ValueKind == JsonValueKind.Null,
                    "cleared bounds are sent as explicit null");
                var saved2 = File.ReadAllText(path);
                const string U = "applicationPreferences.menu.externalBrowser.update";
                const string invalidCode = "menuExternalBrowser.invalid";
                foreach (var (request, code) in new[] {
                    (BridgeEnvelope.Request(U, "stale", 2, new { schemaVersion = 1, patch = new { mode = "external" } }), BridgeErrorCodes.StaleGeneration),
                    (BridgeEnvelope.Request(U, "account", 3, new { schemaVersion = 1, patch = new { mode = "external" } }, new("test", "synthetic", "menu-account")), BridgeErrorCodes.InvalidEnvelope),
                    (BridgeEnvelope.Request(U, "extra", 3, new { schemaVersion = 1, patch = new { mode = "external" }, owner = "x" }), invalidCode),
                    (BridgeEnvelope.Request(U, "nopatch", 3, new { schemaVersion = 1 }), invalidCode),
                    (BridgeEnvelope.Request(U, "twopatch", 3, JsonDocument.Parse("{\"schemaVersion\":1,\"patch\":{\"mode\":\"builtin\"},\"patch\":{\"mode\":\"external\"}}").RootElement.Clone()), invalidCode),
                    (BridgeEnvelope.Request(U, "bad", 3, new { schemaVersion = 1, patch = new { mode = "chrome" } }), invalidCode),
                    (BridgeEnvelope.Request("applicationPreferences.menu.externalBrowser.get", "readextra", 3, new { schemaVersion = 1, mode = "x" }), BridgeErrorCodes.InvalidEnvelope) })
                {
                    var reply = (await dispatcher.DispatchAsync(request)).Response;
                    Require(reply.Status != "ok" && reply.Error?.Code == code, "invalid request denied with " + code + ": " + request.CorrelationId + " got " + reply.Error?.Code);
                    Require(File.ReadAllText(path) == saved2, "denied request keeps the file");
                }
                var invalid = await dispatcher.DispatchAsync(BridgeEnvelope.Request("applicationPreferences.menu.externalBrowser.update", "code", 3,
                    new { schemaVersion = 1, patch = new { mode = "firefox" } }));
                Require(invalid.Response.Error?.Code == "menuExternalBrowser.invalid", "invalid value has a stable code");
            }
            Require(File.ReadAllBytes(menuPath).AsSpan().SequenceEqual(menuBytes), "menu-preferences.v1.json bytes unchanged");
            var legacyAfter = new MenuPreferences073Fixture(root).Read();
            Require(legacyAfter.Revision == legacyBefore.Revision &&
                legacyAfter.Layout.GetRawText() == legacyBefore.Layout.GetRawText() &&
                legacyAfter.Settings.GetRawText() == legacyBefore.Settings.GetRawText(), "0.7.3 reader result unchanged");
            Require(!BridgeRequestPolicy.RequiresAccountContext("applicationPreferences.menu.externalBrowser.get") &&
                !BridgeRequestPolicy.RequiresAccountContext("applicationPreferences.menu.externalBrowser.update") &&
                BridgeRequestPolicy.IsMenuInteraction("applicationPreferences.menu.externalBrowser.update"),
                "routes need no account and use the menu lane");
            Require(ApplicationPreferencesBridgeDispatcher.AdvertisedCapabilities.Contains("applicationPreferences.menu.externalBrowser"),
                "capability advertised");
            Console.WriteLine("PASS menu external browser device file, defaults, validation, unknown fields and 0.7.3 isolation");
        }
        finally { Directory.Delete(root, true); }
    }
}
