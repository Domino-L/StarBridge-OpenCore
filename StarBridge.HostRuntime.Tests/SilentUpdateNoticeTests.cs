using StarBridge.HostRuntime.Updates;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

internal static class SilentUpdateNoticeTests
{
    internal static async Task Verify()
    {
        var passed = 0;
        void Check(bool value, string label) { if (!value) throw new Exception("S4: " + label); passed++; }
        var root = Path.Combine(Path.GetTempPath(), "s4-notices-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var store = new AutoUpdateStore(root, _ => { });
            var current = "0.7.4.3+7";
            var notices = new SilentUpdateNotices(root, () => current);
            Check(store.ReadState().Enabled, "default enabled");
            Check(notices.Read() is null, "no receipt no notice");
            var receipt = new SilentUpdateReceipt("0.7.4.2", "0.7.4.3", DateTimeOffset.UtcNow);
            store.UpdateState(state => state with { LastSilentUpdate = receipt });
            var notice = notices.Read()!;
            Check(notice is { Kind: "updated", FromVersion: "0.7.4.2", ToVersion: "0.7.4.3" }, "installed build suffix normalized");
            Check(notices.Read()?.Id == notice.Id, "read does not consume");
            notices.Seen(new string('a', 64));
            Check(notices.Read()?.Id == notice.Id, "wrong id cannot consume");
            notices.Seen(notice.Id);
            Check(new SilentUpdateNotices(root, () => current).Read() is null, "seen persists across Host restart");
            notices.Seen(notice.Id);
            Check(notices.Read() is null, "duplicate seen idempotent");
            current = "0.7.4.2";
            store.UpdateState(state => state with { LastSilentRollback = new("0.7.4.3", "0.7.4.2", receipt.InstalledAt.AddSeconds(1)) });
            var rollback = notices.Read()!;
            Check(rollback is { Kind: "rollback", FromVersion: "0.7.4.3", ToVersion: "0.7.4.2" }, "rollback supersedes success");
            notices.Seen(notice.Id);
            Check(notices.Read()?.Id == rollback.Id, "stale success acknowledgement cannot consume rollback");
            notices.Seen(rollback.Id);
            Check(new SilentUpdateNotices(root, () => current).Read() is null, "rollback seen durable");
            current = "0.7.4.3";
            Check(notices.Read() is null, "failed installation never resurfaces as success");
            current = "0.7.4.4.0";
            store.UpdateState(state => state with { LastSilentUpdate = new("0.7.4.2", "0.7.4.4", receipt.InstalledAt.AddSeconds(2)) });
            // Five components are invalid, never shown.
            Check(notices.Read() is null, "invalid running version ignored");
            current = "0.7.4.4";
            Check(notices.Read() is { Kind: "updated" }, "later success gets independent notice");
            var fresh = notices.Read()!;
            current = "0.7.4";
            Check(notices.Read() is null, "other installed version ignored");
            current = "0.7.4.4";

            await using var scheduler = new AutoUpdateScheduler(root, "0.7.4.4", "windows-x64", [],
                new Dictionary<string, string>(), new DeviceNetworkAdmission(() => false), new NoNetwork(), new NoNetwork(),
                _ => new NoSource(), () => false,
                () => throw new Exception("No process observations allowed"), () => long.MaxValue,
                (_, _, _) => Task.CompletedTask, diagnostic: _ => { });
            var dispatcher = new FlutterUpdateBridgeDispatcher(null, () => current, () => 0, null, null,
                scheduler, null) { SilentNotices = notices };
            async Task<BridgeEnvelope> Request(string name, object payload, long generation = 0) =>
                (await dispatcher.DispatchAsync(BridgeEnvelope.Request(name, "s4-" + Guid.NewGuid().ToString("N"), generation, payload))).Response;
            var read = await Request(FlutterUpdateBridgeDispatcher.AutoStateRequestName, new { schemaVersion = 1 });
            Check(read.Status == "ok" && read.Payload.GetProperty("enabled").GetBoolean(), "signed-out preference read");
            var write = await Request(FlutterUpdateBridgeDispatcher.AutoPreferencesRequestName, new { schemaVersion = 1, enabled = false });
            Check(write.Status == "ok" && !write.Payload.GetProperty("enabled").GetBoolean(), "signed-out preference save");
            Check(!new AutoUpdateStore(root).ReadState().Enabled, "preference persists");
            Check(new AutoUpdateStore(root).ReadState().LastSilentUpdate?.ToVersion == "0.7.4.4", "preference preserves receipt");
            await Request(FlutterUpdateBridgeDispatcher.AutoPreferencesRequestName, new { schemaVersion = 1, enabled = true });
            Check(new AutoUpdateStore(root).ReadState().Enabled, "re-enable persists");
            foreach (var malformed in new object[] { new { schemaVersion = 2 }, new { schemaVersion = 1, enabled = "false" }, new { schemaVersion = 1, unexpected = true } })
                Check((await Request(FlutterUpdateBridgeDispatcher.AutoPreferencesRequestName, malformed)).Status == "error", "invalid preferences rejected");
            Check((await Request(SilentUpdateNotices.ReadRequest, new { schemaVersion = 1 }, 1)).Status == "error", "stale generation rejected");
            read = await Request(SilentUpdateNotices.ReadRequest, new { schemaVersion = 1 });
            Check(read.Status == "ok" && read.Payload.GetProperty("notice").GetProperty("id").GetString() == fresh.Id, "signed-out notice read");
            foreach (var malformed in new object[] { new { schemaVersion = "1" }, new { schemaVersion = 1, id = "bad" }, new { schemaVersion = 1, id = fresh.Id, extra = true } })
                Check((await Request(SilentUpdateNotices.SeenRequest, malformed)).Status == "error", "invalid acknowledgement rejected");
            Check(notices.Read()?.Id == fresh.Id, "invalid requests do not consume");
            Check((await Request(SilentUpdateNotices.SeenRequest, new { schemaVersion = 1, id = fresh.Id })).Status == "ok", "signed-out seen request");
            Check(new SilentUpdateNotices(root, () => current).Read() is null, "bridge acknowledgement durable");
            dispatcher.Dispose();
            foreach (var bad in new[] { receipt with { FromVersion = null! }, receipt with { ToVersion = "bad" }, receipt with { InstalledAt = default } }) {
                store.UpdateState(state => state with { LastSilentUpdate = bad, LastSilentRollback = null });
                Check(notices.Read() is null, "malformed receipt ignored");
            }
            var statePath = Path.Combine(store.OpenDirectories().Root.Path, "state.json");
            File.WriteAllText(statePath, "{broken", System.Text.Encoding.UTF8);
            Check(notices.Read() is null, "corrupt JSON does not crash");
            File.WriteAllText(statePath, "{\"lastSilentUpdate\":{\"installedAt\":false}}", System.Text.Encoding.UTF8);
            Check(notices.Read() is null, "bad date type does not crash");
            Check(!InstalledUpdateRecoveryNotice.NeedsLegacyNotice("0.7.4.2") && InstalledUpdateRecoveryNotice.NeedsLegacyNotice("0.7.4.1"), "only old restored clients need helper popup");
            Console.WriteLine($"SUMMARY S4UI passed={passed} failed=0");
        }
        finally { Directory.Delete(root, true); }
    }
    private sealed class NoNetwork : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw new Exception("S4 must not send network requests");
    }
    private sealed class NoSource : IApplicationUpdateSource
    {
        public Task<ApplicationUpdateCheck> CheckForUpdateAsync(CancellationToken cancellation = default) =>
            throw new Exception("No legacy checks allowed");
        public void Dispose() { }
    }
}
