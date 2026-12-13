using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Overlay;
using StarBridge.NativeBridge;
using StarBridge.Core.Overlay;

internal static class OverlaySceneChoiceTests
{
    private static readonly BridgeAccountContext Owner = new("test", "scm", "synthetic-scene-owner");
    private static void Check(bool condition, string message) { if (!condition) throw new Exception(message); }
    internal static async Task BridgeAndPersistence()
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-scene-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var store = new OverlaySceneChoiceStore(root);
            var reader = new Reader();
            InformationOverlayRoomContent? room = null;
            (bool Known, string? Room) presetRoom = (false, null);
            (BridgeAccountContext? Owner, long Generation) scope = (Owner, 1);
            InformationOverlayModuleDemand? demand = null;
            OverlaySourceLease? roomLease = null;
            using var source = new OverlayCommunitySource(() => scope, reader, false, choiceStore: store, room: () => room,
                presetRoomTrigger: () => presetRoom, moduleDemand: () => demand, moduleRoomLease: () => roomLease);
            async Task<BridgeEnvelope> Send(string mode, long revision, string? code = null) =>
                (await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.SelectRequest, Guid.NewGuid().ToString(), scope.Generation,
                    new { schemaVersion = 1, revision, mode, code }, scope.Owner), default)).Response;
            var read = await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.ReadRequest, "read", 1,
                new { schemaVersion = 1 }, Owner), default);
            Check(read.Response.Error is null && read.Response.Payload.GetProperty("organizations").GetArrayLength() == 2, "Read real authorized targets.");
            Check(read.Response.Payload.GetProperty("actualId").GetString() == "local" &&
                read.Response.Payload.GetProperty("status").GetString() == "local",
                "Automatic settles on local with two organizations and no fleet or recent page.");
            Check(!read.Response.Payload.TryGetProperty("automaticPresetSourceId", out _),
                "Unknown room membership cannot manufacture an automatic preset trigger.");
            presetRoom = (true, null);
            async Task<BridgeEnvelope> Focus(string code) =>
                (await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.FocusRequest, Guid.NewGuid().ToString(), scope.Generation,
                    new { schemaVersion = 1, code }, scope.Owner), default)).Response;
            Check((await Focus("B")).Error is null, "Authorized page focus accepted.");
            await source.RefreshAsync();
            Check(source.Mode == "auto" && source.Read()?.Code == "B" && store.Read(Owner).Revision == 0,
                "Automatic source follows page without persisting a manual choice.");
            using (var restartedAuto = new OverlayCommunitySource(() => scope, reader, false, choiceStore: new(root)))
            {
                await restartedAuto.RefreshAsync();
                var context = restartedAuto.CaptureResolutionContext(Owner, 1, null)!;
                Check(OverlayModuleSourceResolver.Resolve(OverlayPresetSources.Default, context).PresetSource.Id == "B",
                    "After restart automatic uses the persisted organization page with a fresh lease.");
            }
            Check((await Focus("A")).Error is null, "Second organization focus accepted.");
            await source.RefreshAsync();
            Check(source.Read()?.Code == "A", "Automatic source follows organization switches.");
            Check((await Focus("A")).Payload.GetProperty("automaticPresetSourceId").GetString() == "org:A",
                "Preset trigger uses the shared C7 resolution result, independent of a preset binding.");
            presetRoom = (false, null);
            Check(!(await Focus("A")).Payload.TryGetProperty("automaticPresetSourceId", out _),
                "Unknown/expired room membership suppresses switching instead of restoring.");
            presetRoom = (true, "room-one");
            Check((await Focus("A")).Payload.GetProperty("automaticPresetSourceId").GetString() == "room:room-one",
                "Confirmed room identity drives entry and distinguishes different rooms.");
            presetRoom = (true, null);
            var choiceDirectory = Path.Combine(root, "overlay-source-v1");
            var roomPolicy = new OverlayPresetSources(new(OverlaySourceMode.Room));
            roomLease = new(OverlaySourceMode.Room, "room-one", OverlaySceneChoiceStore.Hash(Owner), 1, DateTimeOffset.UtcNow.AddMinutes(1));
            demand = new(roomPolicy, [OverlaySourceModule.Members]);
            var bound = (await Focus("A")).Payload;
            Check(bound.GetProperty("presetBindingId").GetString() == "room" && bound.GetProperty("actualId").GetString() == "room" &&
                bound.GetProperty("mode").GetString() == "auto", "Picker uses preset binding without replacing persisted account choice.");
            var preview = bound.GetProperty("resolvedSourceIds");
            Check(preview.GetProperty("auto").GetString() == "room" && preview.GetProperty("room").GetString() == "room" &&
                preview.GetProperty("org:A").GetString() == "org:A",
                "Preview uses the native automatic/explicit resolution rules without inferring them from selected mode.");
            demand = new(roomPolicy, [OverlaySourceModule.Members], new(OverlaySceneChoiceStore.Hash(Owner), 1,
                new(OverlaySourceMode.Community, "A", OverlaySceneChoiceStore.Hash(Owner))));
            var temporary = (await Focus("A")).Payload;
            Check(temporary.GetProperty("temporarySourceId").GetString() == "org:A" && temporary.GetProperty("actualId").GetString() == "org:A" &&
                store.Read(Owner).Revision == 0, "Both picker labels resolve the same temporary > preset > account precedence, without saving.");
            demand = new(roomPolicy, [], new(OverlaySceneChoiceStore.Hash(Owner), 2, OverlaySourceBinding.Automatic));
            Check(!(await Focus("A")).Payload.TryGetProperty("temporarySourceId", out _), "Picker drops old-generation temporary selection.");
            demand = null; roomLease = null;
            Directory.CreateDirectory(choiceDirectory);
            var lockPath = Path.Combine(choiceDirectory, OverlaySceneChoiceStore.Hash(Owner) + ".json.lock");
            using (var locked = new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
                Check((await Send("room", 0)).Error?.Code == "overlayScenes.storage_unavailable", "Synthetic save lock failure is reported without changing the selected scope.");
            Check(source.CaptureResolutionContext(Owner, 1, null)?.FocusedCommunityCode == "A" && source.Mode == "auto",
                "A failed preference write cannot reset same-account focus or unlock a source budget.");
            room = new("room", "Room", "", 4, "", [], []);
            Check((await Focus("B")).Payload.GetProperty("actualId").GetString() == "room",
                "Existing current-room priority remains unchanged in automatic mode");
            room = null;
            Check((await Focus("unknown")).Error is not null, "Unknown focus rejected.");
            Check((await Send("community", 0, "B")).Error is null, "Select specific organization.");
            Check(source.CaptureResolutionContext(Owner, 1, null)?.FocusedCommunityCode == "B",
                "Manual choice keeps the last opened page.");
            await source.RefreshAsync();
            Check(source.Read()?.Code == "B" && source.Mode == "community", "Native source follows selection.");
            Check((await Focus("A")).Error is null, "Page context can update in manual mode.");
            Check(source.CaptureResolutionContext(Owner, 1, null)?.FocusedCommunityCode == "A",
                "C7 later page navigation becomes automatic focus without changing the manual account choice.");
            await source.RefreshAsync();
            Check(source.Read()?.Code == "B" && store.Read(Owner).Code == "B", "Manual source does not follow page.");
            using var restarted = new OverlayCommunitySource(() => scope, reader, false, choiceStore: new(root));
            Check(restarted.Mode == "community", "Restart restores choice without reprompt.");
            await restarted.RefreshAsync();
            Check(restarted.Read()?.Code == "B", "Restart preserves exact organization.");
            Check((await Send("auto", 0)).Error?.Code == "overlayScenes.conflict", "Reject stale revision.");
            Check((await Send("fleet", 1, "B")).Error is not null, "Fleet cannot carry an organization code.");
            Check((await Send("community", 1, "unknown")).Error is not null, "Reject unknown target.");
            reader.Fail = true;
            Check((await Send("room", 1)).Error is null, "Room choice works while directory offline.");
            Check(store.Read(Owner).Mode == "room", "Choice persisted atomically.");
            Check((await Send("auto", 2)).Error is null, "Auto choice is also independent of directory.");
            reader.Fail = false;
            await source.RefreshAsync();
            Check(source.Read()?.Code == "A", "Returning to automatic uses the page visited during manual mode");
            var old = scope;
            scope = (Owner with { Subject = "synthetic-other" }, 2);
            Check(source.Mode == "auto" && source.Read() is null, "Account switch clears old content/choice.");
            Check(store.ReadRecentPage(scope.Owner!) == (false, null), "Another account has no recent page.");
            var stale = await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.SelectRequest, "stale", old.Generation,
                new { schemaVersion = 1, revision = 3, mode = "room", code = (string?)null }, old.Owner), default);
            Check(stale.Response.Error is not null && store.Read(scope.Owner!).Revision == 0, "Late owner cannot write new account.");
            Check(store.Read(Owner).Revision == 3, "Other owner did not mutate original choice.");
            reader.Fail = false;
            reader.Targets = [new("A", "Organization", "a")];
            scope = (Owner, 3);
            Check((await Send("community", 3, "B")).Error is not null, "Leaving an organization revokes selection authority.");
            await RecentPageFailuresAndRollback(root, store, reader);
        }
        finally { Directory.Delete(root, true); }
    }

    private static async Task RecentPageFailuresAndRollback(string root, OverlaySceneChoiceStore store, Reader reader)
    {
        var hash = OverlaySceneChoiceStore.Hash(Owner);
        var directory = Path.Combine(root, "overlay-source-v1");
        var basePath = Path.Combine(directory, hash + ".json");
        var pagePath = Path.Combine(directory, hash + ".recent-page.json");
        var original = File.ReadAllText(basePath);
        Check(store.SaveRecentPage(Owner, "community", "A", () => true), "Recent page persisted.");
        var strict = new System.Text.Json.JsonSerializerOptions(System.Text.Json.JsonSerializerDefaults.Web)
        { UnmappedMemberHandling = System.Text.Json.Serialization.JsonUnmappedMemberHandling.Disallow };
        // 0.7.3 (54df1082) deserializes schemaVersion, ownerHash and choice with strict unknown-member handling.
        var legacy = System.Text.Json.JsonSerializer.Deserialize<Legacy073SourceFile>(File.ReadAllText(basePath), strict);
        Check(File.ReadAllText(basePath) == original &&
            legacy is { SchemaVersion: 1, Choice: { Mode: "auto", Revision: 3 } } && legacy.OwnerHash == hash,
            "The 0.7.3 reader still accepts the unchanged main file after a recent-page write.");
        File.WriteAllText(pagePath, "{");
        Check(store.ReadRecentPage(Owner) == (false, null), "Malformed recent-page data is ignored.");
        File.Delete(pagePath);
        Directory.CreateDirectory(pagePath);
        using var source = new OverlayCommunitySource(() => (Owner, 4), reader, false, choiceStore: new(root));
        var focus = await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.FocusRequest, "focus-write-failure",
            4, new { schemaVersion = 1, code = "A" }, Owner), default);
        Check(focus.Response.Error is null && source.CaptureResolutionContext(Owner, 4, null)?.FocusedCommunityCode is null,
            "A recent-page write failure leaves automatic without a recent-page record.");
    }

    private sealed record Legacy073SourceFile(int SchemaVersion, string OwnerHash, OverlaySceneChoice Choice);
    internal static Task StoreGuards()
    {
        Check(!OverlaySceneChoiceStore.Valid("community", " A") && !OverlaySceneChoiceStore.Valid("community", "A ") &&
            OverlaySceneChoiceStore.Valid("community", "A"), "Saved codes obey the same exact-key contract as module sources.");
        var root = Path.Combine(Path.GetTempPath(), "overlay-scene-store-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var store = new OverlaySceneChoiceStore(root);
            Check(store.Read(Owner).Mode == "auto", "Fresh account defaults automatic.");
            try { store.Save(Owner, 0, "room", null, () => false); throw new Exception("Late write accepted."); }
            catch (OperationCanceledException) { }
            Check(store.Read(Owner).Revision == 0, "Late writes leave no choice.");
            store.Save(Owner, 0, "community", "B", () => true);
            var path = Directory.GetFiles(Path.Combine(root, "overlay-source-v1"), "*.json").Single();
            File.WriteAllText(path, "{}");
            try { store.Read(Owner); throw new Exception("Corrupt choice silently reset."); }
            catch (InvalidDataException) { }
        }
        finally { Directory.Delete(root, true); }
        return Task.CompletedTask;
    }
    internal static async Task ClosedOverlayKeepsOrganizationSources()
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-closed-source-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var clock = DateTimeOffset.UtcNow;
            var owner = OverlaySceneChoiceStore.Hash(Owner);
            InformationOverlayModuleDemand? demand = new(OverlayPresetSources.Default, [OverlaySourceModule.Members]);
            using var source = new OverlayCommunitySource(() => (Owner, 1), new Reader(), false, now: () => clock,
                choiceStore: new(root), presetRoomTrigger: () => (true, null), moduleDemand: () => demand);
            async Task<System.Text.Json.JsonElement> Read() => (await source.DispatchAsync(BridgeEnvelope.Request(
                OverlayCommunitySource.ReadRequest, Guid.NewGuid().ToString(), 1, new { schemaVersion = 1 }, Owner), default)).Response.Payload;
            Check((await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.SelectRequest, "select", 1,
                new { schemaVersion = 1, revision = 0, mode = "community", code = "A" }, Owner), default)).Response.Error is null,
                "Organization choice saved.");
            // The overlay is closed: no display demand ever renews the organization read.
            clock = clock.AddMinutes(10);
            var closed = await Read();
            Check(closed.GetProperty("status").GetString() == "ready" && closed.GetProperty("actualId").GetString() == "org:A",
                "A closed overlay still shows the chosen organization, not an unavailable source.");
            var preview = closed.GetProperty("resolvedSourceIds");
            Check(preview.GetProperty("org:A").GetString() == "org:A" && preview.GetProperty("org:B").GetString() == "org:B",
                "Every directory organization previews as readable.");
            Check(source.CaptureResolutionContext(Owner, 1, null)?.Communities.Count == 0,
                "Native display still has no lease without a real read.");
            demand = new(new OverlayPresetSources(OverlaySourceBinding.Automatic), [OverlaySourceModule.Members]);
            Check((await Read()).GetProperty("actualId").GetString() == "local",
                "An automatic preset does not treat a manual account choice as a recent page or preview leases as display leases.");
            demand = new(new OverlayPresetSources(new(OverlaySourceMode.Community, "Z", owner)), [OverlaySourceModule.Members]);
            Check((await Read()).GetProperty("status").GetString() is "bindingUnavailable" or "unavailable",
                "An organization outside the directory is still reported.");
        }
        finally { Directory.Delete(root, true); }
    }
    private class Reader : IOverlayCommunityReader
    {
        internal bool Fail;
        internal IReadOnlyList<OverlayCommunityTarget> Targets = [new("A", "Organization", "a"), new("B", "Organization", "b")];
        public Task<IReadOnlyList<OverlayCommunityTarget>> ReadTargetsAsync(BridgeAccountContext owner, CancellationToken token) =>
            Fail ? throw new AccountBridgeHostException("communities.unavailable", true) : Task.FromResult(Targets);
        public Task<InformationOverlayCommunityContent> ReadContentAsync(BridgeAccountContext owner, OverlayCommunityTarget target, CancellationToken token) =>
            Task.FromResult(new InformationOverlayCommunityContent(target.Code, target.Name, []));
    }

    internal static async Task LocalChoiceBypassesSlowCatalog()
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-slow-catalog-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        var reader = new SlowReader();
        using var source = new OverlayCommunitySource(() => (Owner, 1), reader, false, choiceStore: new(root));
        Task<BridgeDispatchBatch>? read = null;
        Task<BridgeDispatchBatch>? select = null;
        try
        {
            read = source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.ReadRequest, "read", 1,
                new { schemaVersion = 1 }, Owner), default).AsTask();
            await reader.Started.Task.WaitAsync(TimeSpan.FromSeconds(2));
            select = source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.SelectRequest, "select", 1,
                new { schemaVersion = 1, revision = 0, mode = "room" }, Owner), default).AsTask();
            Check(await Task.WhenAny(select, Task.Delay(500)) == select,
                "A local room choice must not wait behind an unrelated network catalog read.");
            Check((await select).Response.Error is null && source.Mode == "room", "Room choice persists while catalog is pending.");
        }
        finally
        {
            reader.Release.TrySetResult([]);
            if (read is not null) await read;
            if (select is not null) await select;
            Directory.Delete(root, true);
        }
    }
    internal static async Task LaterFocusWinsOverSlowEarlierFocus()
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-focus-order-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var store = new OverlaySceneChoiceStore(root);
            var reader = new SlowFleetReader();
            (BridgeAccountContext? Owner, long Generation) scope = (Owner, 1);
            var source = new OverlayCommunitySource(() => scope, reader, false, choiceStore: store);
            Task<BridgeDispatchBatch> Send(string name, object payload) => source.DispatchAsync(
                BridgeEnvelope.Request(name, Guid.NewGuid().ToString(), scope.Generation, payload, scope.Owner), default).AsTask();
            Task<BridgeDispatchBatch> Focus(string code) =>
                Send(OverlayCommunitySource.FocusRequest, new { schemaVersion = 1, code });
            var timeout = TimeSpan.FromSeconds(5);

            try
            {
                // Community focus shares a catalog gate. Fleet focus probes its own catalog first.
                var earlier = Send(OverlayCommunitySource.FocusFleetRequest, new { schemaVersion = 1 });
                Check(await Task.WhenAny(reader.Started.Task, Task.Delay(timeout)) == reader.Started.Task,
                    "Earlier fleet focus did not reach its membership probe.");
                var later = Focus("B");
                Check(await Task.WhenAny(later, Task.Delay(timeout)) == later,
                    "Later community focus must finish while the earlier fleet probe is pending.");
                Check((await later).Response.Error is null && !earlier.IsCompleted &&
                    store.ReadRecentPage(Owner) == (false, "B"),
                    "Later community focus must save B before the earlier fleet focus can finish.");

                reader.Release.TrySetResult(new(OverlayCommunitySource.FleetId, "Fleet", "synthetic-fleet"));
                Check(await Task.WhenAny(earlier, Task.Delay(timeout)) == earlier,
                    "Earlier fleet focus did not finish after its probe was released.");
                Check((await earlier).Response.Error is null, "Superseded fleet focus must still succeed.");
                Check(source.CaptureResolutionContext(Owner, 1, null) is
                    { FocusedCommunityCode: "B", FocusedFleet: false },
                    "Superseded fleet focus must leave B as the in-memory recent page.");

                using (var restarted = new OverlayCommunitySource(() => (Owner, 1), new Reader(), false, choiceStore: new(root)))
                {
                    var read = await restarted.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.ReadRequest,
                        "read-after-focus-race", 1, new { schemaVersion = 1 }, Owner), default);
                    Check(read.Response.Error is null &&
                        restarted.CaptureResolutionContext(Owner, 1, null)?.FocusedCommunityCode == "B",
                        "A new source must restore B from the same recent-page store.");
                }

                scope = (Owner, 2);
                Check((await Focus("A")).Response.Error is null && store.ReadRecentPage(Owner) == (false, "A"),
                    "The first focus in a new session generation must update the same owner's recent page.");

                var other = Owner with { Subject = "synthetic-focus-other" };
                scope = (other, 2);
                Check((await Focus("B")).Response.Error is null && store.ReadRecentPage(other) == (false, "B") &&
                    store.ReadRecentPage(Owner) == (false, "A"),
                    "The first focus for a new owner must save only that owner's recent page.");
            }
            finally
            {
                reader.Release.TrySetResult(null);
                await source.RetireAsync();
            }
        }
        finally { Directory.Delete(root, true); }
    }

    internal static async Task ArrivalOrderBeatsDispatchOrder()
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-focus-arrival-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        var timeout = TimeSpan.FromSeconds(5);
        try
        {
            await DispatchInReverse(stamped: true);
            await DispatchInReverse(stamped: false);
            await Task.WhenAll(FleetProbeTimesOut(superseded: true), FleetProbeTimesOut(superseded: false));
        }
        finally { Directory.Delete(root, true); }

        static BridgeEnvelope FleetFocus() => BridgeEnvelope.Request(OverlayCommunitySource.FocusFleetRequest,
            "fleet-focus", 1, new { schemaVersion = 1 }, Owner);
        static BridgeEnvelope CommunityFocus() => BridgeEnvelope.Request(OverlayCommunitySource.FocusRequest,
            "community-focus", 1, new { schemaVersion = 1, code = "B" }, Owner);

        async Task DispatchInReverse(bool stamped)
        {
            var path = Path.Combine(root, stamped ? "stamped" : "unstamped");
            var store = new OverlaySceneChoiceStore(path);
            var reader = new SlowFleetReader();
            reader.Release.SetResult(new(OverlayCommunitySource.FleetId, "Fleet", "synthetic-fleet"));
            using var source = new OverlayCommunitySource(() => (Owner, 1), reader, false, choiceStore: store);
            var fleet = FleetFocus();
            var community = CommunityFocus();
            if (stamped)
            {
                BridgeArrivalOrder.Stamp(fleet);
                BridgeArrivalOrder.Stamp(community);
            }

            var communityResponse = (await source.DispatchAsync(community, default)).Response;
            Check(communityResponse.Error is null && store.ReadRecentPage(Owner) == (false, "B"),
                "Community focus must save B before fleet focus is dispatched.");
            var fleetResponse = (await source.DispatchAsync(fleet, default)).Response;
            Check(fleetResponse.Error is null, "Fleet focus must succeed in both dispatch-order cases.");

            if (stamped)
            {
                Check(source.CaptureResolutionContext(Owner, 1, null) is { FocusedCommunityCode: "B", FocusedFleet: false },
                    "Stamped focus follows arrival order when dispatch order is reversed.");
                using var restarted = new OverlayCommunitySource(() => (Owner, 1), new Reader(), false, choiceStore: new(path));
                var read = await restarted.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.ReadRequest,
                    "read-after-reversed-dispatch", 1, new { schemaVersion = 1 }, Owner), default);
                Check(read.Response.Error is null && restarted.CaptureResolutionContext(Owner, 1, null)?.FocusedCommunityCode == "B",
                    "A new source must restore B after reversed dispatch of stamped requests.");
            }
            else
            {
                Check(source.CaptureResolutionContext(Owner, 1, null) is { FocusedCommunityCode: null, FocusedFleet: true } &&
                    store.ReadRecentPage(Owner) == (true, null),
                    "Unstamped focus follows dispatch order and saves the fleet page.");
            }
        }

        async Task FleetProbeTimesOut(bool superseded)
        {
            var path = Path.Combine(root, superseded ? "superseded-timeout" : "current-timeout");
            var store = new OverlaySceneChoiceStore(path);
            var reader = new SlowFleetReader();
            var source = new OverlayCommunitySource(() => (Owner, 1), reader, false, choiceStore: store);
            try
            {
                var fleet = FleetFocus();
                BridgeArrivalOrder.Stamp(fleet);
                var earlier = source.DispatchAsync(fleet, default).AsTask();
                Check(await Task.WhenAny(reader.Started.Task, Task.Delay(timeout)) == reader.Started.Task,
                    "Fleet focus must reach the membership probe before its deadline.");
                if (superseded)
                {
                    var community = CommunityFocus();
                    BridgeArrivalOrder.Stamp(community);
                    var later = await source.DispatchAsync(community, default).AsTask().WaitAsync(timeout);
                    Check(later.Response.Error is null && !earlier.IsCompleted && store.ReadRecentPage(Owner) == (false, "B"),
                        "Community focus must save B while the earlier fleet probe is pending.");
                }

                // Leave the fleet probe pending so DispatchAsync's own deadline cancels it.
                var response = (await earlier.WaitAsync(TimeSpan.FromSeconds(30))).Response;
                if (superseded)
                {
                    Check(response.Error is null, "Superseded fleet focus must still succeed after its probe times out.");
                    Check(source.CaptureResolutionContext(Owner, 1, null) is { FocusedCommunityCode: "B", FocusedFleet: false } &&
                        store.ReadRecentPage(Owner) == (false, "B"),
                        "A superseded timeout must leave B as the current and persisted recent page.");
                }
                else
                {
                    Check(response.Error?.Code == "overlayScenes.read_failed" && store.ReadRecentPage(Owner) == (false, null),
                        "A fleet probe timeout without a newer focus must report read_failed without saving a page.");
                }
            }
            finally
            {
                reader.Release.TrySetResult(null);
                await source.RetireAsync();
            }
        }
    }

    private sealed class SlowFleetReader : Reader, IOverlayFleetReader
    {
        internal readonly TaskCompletionSource Started = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource<OverlayCommunityTarget?> Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<OverlayCommunityTarget?> ReadFleetTargetAsync(BridgeAccountContext owner, CancellationToken token)
        {
            Started.TrySetResult();
            return Release.Task.WaitAsync(token);
        }
        public Task<InformationOverlayCommunityContent> ReadFleetContentAsync(BridgeAccountContext owner,
            OverlayCommunityTarget target, Action<InformationOverlayCommunityContent>? rosterReady,
            bool communication, CancellationToken token) => throw new NotSupportedException();
        public Task<OverlayActivityCursor> WaitFleetChangesAsync(BridgeAccountContext owner, long generation,
            OverlayActivityCursor after, CancellationToken token) => throw new NotSupportedException();
    }

    private sealed class SlowReader : IOverlayCommunityReader
    {
        internal readonly TaskCompletionSource Started = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource<IReadOnlyList<OverlayCommunityTarget>> Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<IReadOnlyList<OverlayCommunityTarget>> ReadTargetsAsync(BridgeAccountContext owner, CancellationToken token)
        { Started.TrySetResult(); return Release.Task.WaitAsync(token); }
        public Task<InformationOverlayCommunityContent> ReadContentAsync(BridgeAccountContext owner, OverlayCommunityTarget target, CancellationToken token) =>
            throw new NotSupportedException();
    }
}
