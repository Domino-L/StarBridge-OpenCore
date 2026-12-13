using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static class IdleWakeupTests
{
    private static readonly BridgeAccountContext Owner = new("test", "fixture.invalid", "idle-fixture");
    private static void Require(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }
    private sealed class Files : IDisposable
    {
        internal string Root { get; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "Temp", "sb-idle-" + Guid.NewGuid().ToString("N"));
        internal Files() => Directory.CreateDirectory(Root);
        public void Dispose() => Directory.Delete(Root, true);
    }
    private static string Identity(string name) => $"<2026-09-04T12:00:10Z> [Notice] nickname=\"{name}\" playerGEID=12345\n";
    private sealed class Clock : TimeProvider
    { public override DateTimeOffset GetUtcNow() => DateTimeOffset.Parse("2026-09-04T12:00:30Z"); }

    internal static Task HistoricalLogDoesNotReopen()
    {
        using var files = new Files();
        var path = Path.Combine(files.Root, "StarCitizen", "LIVE", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, Identity("Pilot_A"));
        using var runtime = new GameLogRuntime(new GameLogSettingsStore(files.Root), () => (Owner, 1),
            () => "Pilot_A", () => new("notRunning"), new Clock(), startTimer: false);
        var selected = runtime.Dispatch(BridgeEnvelope.Request("gameLog.select", Guid.NewGuid().ToString("N"), 1,
            new { schemaVersion = 1, path }, Owner));
        Require(selected.Response.Status == "ok", "Select stopped-game log");
        runtime.Sample();
        Require(runtime.RecentDetectedHandle == "Pilot_A", "Startup historical identity retained");
        // Deny data reads, but permit attribute-only handles. An unchanged idle sample must succeed.
        using (var blocked = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Write | FileShare.Delete))
        {
            runtime.Sample(); runtime.Sample();
            Require(runtime.RecentDetectedHandle == "Pilot_A", "Idle sample must not reopen Game.log content or anchor");
        }
        var stamp = File.GetLastWriteTimeUtc(path);
        var replacement = Path.Combine(files.Root, "replacement");
        File.WriteAllText(replacement, Identity("Pilot_B"));
        File.SetLastWriteTimeUtc(replacement, stamp);
        File.Move(replacement, path, true);
        runtime.Sample();
        Require(runtime.RecentDetectedHandle == "Pilot_B", "Same-size/time replacement detected on next sample");
        File.WriteAllText(path, ""); runtime.Sample();
        Require(runtime.RecentDetectedHandle is null, "Truncation detected on next sample");
        File.AppendAllText(path, Identity("Pilot_C")); runtime.Sample();
        Require(runtime.RecentDetectedHandle == "Pilot_C", "Append detected on next sample");
        var suffix = new string('x', 300) + "\n";
        File.WriteAllText(path, Identity("Pilot_C") + suffix); runtime.Sample();
        stamp = File.GetLastWriteTimeUtc(path);
        File.WriteAllText(path, Identity("Pilot_D") + suffix); File.SetLastWriteTimeUtc(path, stamp);
        runtime.Sample();
        Require(runtime.RecentDetectedHandle == "Pilot_D", "ChangeTime detects rewrite outside unchanged anchor");
        var reader = new GameLogIdentityReader(); var contentReads = 0;
        reader.BeforeCatchUpCheck = () => contentReads++;
        reader.ReadRecentWhenIdle(path, new Clock().GetUtcNow());
        using (var writer = new FileStream(path, FileMode.Open, FileAccess.Write, FileShare.ReadWrite))
        {
            writer.Write(System.Text.Encoding.UTF8.GetBytes(Identity("Pilot_E") + suffix)); writer.Flush(true);
            Require(reader.ReadRecentWhenIdle(path, new Clock().GetUtcNow()).Handle == "Pilot_E",
                "In-place rewrite is detected while writer is still open");
        }
        Require(contentReads == 2, $"Changed content must disable metadata reuse, actual {contentReads}");
        reader.ReadRecent(path, new Clock().GetUtcNow());
        Require(contentReads == 3, "Explicit identity checks remain fresh");
        // Catch up a file larger than the per-read budget, then append one identity.
        // A metadata change must not restart historical replay and delay this append.
        File.WriteAllText(path, Identity("Pilot_E") + string.Concat(Enumerable.Repeat(new string('x', 1023) + "\n", 16385)));
        reader = new GameLogIdentityReader();
        reader.ReadRecentWhenIdle(path, new Clock().GetUtcNow());
        Require(reader.ReadRecentWhenIdle(path, new Clock().GetUtcNow()).Handle == "Pilot_E", "Large log catches up");
        File.AppendAllText(path, Identity("Pilot_F").Replace("12:00:10Z", "12:00:11Z"));
        Require(reader.ReadRecentWhenIdle(path, new Clock().GetUtcNow()).Handle == "Pilot_F",
            "Large-log append must be visible in one sample without replaying history");
        return Task.CompletedTask;
    }

    internal static Task PendingFilesDoNotReparse()
    {
        using var files = new Files();
        var first = new AchievementOutbox(files.Root);
        var hangar = new HangarAchievementOutbox(files.Root);
        var city = new CityAchievementOutbox(files.Root);
        var contract = new ContractAchievementStore(files.Root);
        using (var lease = first.Open(Owner)) lease.Save(null, () => true);
        using (var lease = hangar.Open(Owner)) lease.Save(null, () => true);
        using (var lease = city.Open(Owner)) lease.Save(CityAchievementOutbox.State.Empty, () => true);
        using (var lease = contract.Open(Owner)) lease.Save(ContractAchievementStore.State.Empty, () => true);
        void ReadAll()
        {
            using (var lease = first.Open(Owner)) Require(lease.Read() is null, "First entry empty");
            using (var lease = hangar.Open(Owner)) Require(lease.Read() is null, "Hangar empty");
            using (var lease = city.Open(Owner)) Require(lease.Read().Pending.Length == 0, "City empty");
            using (var lease = contract.Open(Owner)) Require(lease.Read().Runs.Length == 0, "Contracts empty");
        }
        ReadAll();
        var paths = Directory.GetFiles(files.Root, "*.json", SearchOption.AllDirectories);
        var blocks = paths.Select(p => new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.Write | FileShare.Delete)).ToArray();
        try { ReadAll(); ReadAll(); }
        finally { foreach (var block in blocks) block.Dispose(); }
        var observation = new FirstEntryObservation(1, FirstEntryObservation.HashHandle("Pilot_A"), "LIVE");
        using (var lease = first.Open(Owner)) lease.Save(observation, () => true);
        using (var lease = first.Open(Owner)) Require(lease.Read() == observation, "New pending replaces cached empty value");
        using (var lease = new AchievementOutbox(files.Root).Open(Owner))
            Require(lease.Read() == observation, "Restart retains pending evidence");
        using (var lease = city.Open(Owner)) lease.Save(new([], ["orison"]), () => true);
        using (var lease = city.Open(Owner))
        {
            var value = lease.Read(); value.Confirmed[0] = "area18";
            Require(lease.Read().Confirmed.SequenceEqual(new[] { "orison" }), "Caller cannot mutate cached city state");
        }
        // Cache cannot hide corruption, including a rewrite with the previous last-write time.
        // NTFS ChangeTime follows the system clock tick (about 15.6 ms on many VMs). Wait past
        // one tick so the rewrite is not stamped in the same tick as the cached save.
        Thread.Sleep(100);
        foreach (var path in paths)
        {
            var timestamp = File.GetLastWriteTimeUtc(path);
            var bytes = File.ReadAllBytes(path); bytes[0] = (byte)'!';
            File.WriteAllBytes(path, bytes); File.SetLastWriteTimeUtc(path, timestamp);
        }
        var rejected = 0;
        void Reject(Action action) { try { action(); } catch (Exception e) when (e is System.Text.Json.JsonException or InvalidDataException) { rejected++; } }
        Reject(() => { using var lease = first.Open(Owner); lease.Read(); });
        Reject(() => { using var lease = hangar.Open(Owner); lease.Read(); });
        Reject(() => { using var lease = city.Open(Owner); lease.Read(); });
        Reject(() => { using var lease = contract.Open(Owner); lease.Read(); });
        Require(rejected == 4, "All four outboxes must reject changed corrupt content");
        return Task.CompletedTask;
    }

    internal static async Task PrivacyRoundReadsOneSnapshot()
    {
        using var files = new Files();
        var store = new LocalPrivacyStore(files.Root);
        var input = new PrivacyPublicationInput(Owner, 1, "Pilot_A", true, null, GameLogSessionSnapshot.Empty);
        var settings = new LocalPrivacySettings(true, new(PlayerSharedStateFields.Presence, false, false, []), new(0, false));
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), settings, () => true);
        var reads = 0;
        store.BeforePublicationFileRead = () => reads++;
        using var publisher = new PrivacyPublication(store, () => input,
            (_, _, _) => throw new InvalidOperationException("Unconsented settings must never publish"), startTimer: false);
        await publisher.TickAsync();
        Require(reads == 1, $"One inactive round must read one settings snapshot, actual {reads}");
        await publisher.TickAsync();
        Require(reads == 2, "Next round must read again");
        foreach (var change in new[] { "revoke", "pause", "owner" })
        {
            using var guardedFiles = new Files();
            var guardedStore = new LocalPrivacyStore(guardedFiles.Root);
            guardedStore.Save(Owner, 0, Guid.NewGuid().ToString("N"), settings, () => true);
            guardedStore.SetPublicationConsent(Owner, 1, true, () => true);
            var current = input; var atAdmission = false; var rejected = 0; var admitted = 0;
            using var guarded = new PrivacyPublication(guardedStore, () => current, (request, data, _) =>
            {
                if (request.RequirePositiveAdmission is null) return Task.CompletedTask;
                atAdmission = true;
                try { request.RequirePositiveAdmission!(); admitted++; }
                catch (OperationCanceledException) { rejected++; throw; }
                return Task.CompletedTask;
            }, startTimer: false, visibility: () =>
            {
                // Revoke DURING the admission visibility observation. The policy fence
                // must read after that callback, never reuse the round's earlier policy.
                if (atAdmission)
                {
                    atAdmission = false;
                    if (change == "revoke") guardedStore.SetPublicationConsent(Owner, 1, false, () => true);
                    else if (change == "pause") guardedStore.SetPublicationPaused(Owner, 1, true, () => true);
                    else current = input with { Owner = Owner with { Subject = "other-fixture" }, Generation = 2 };
                }
                return PlayerPresenceVisibilityMode.Online;
            });
            await guarded.TickAsync();
            Require(rejected == 1 && admitted == 0, $"Admission must freshly reject {change}, rejected={rejected}, admitted={admitted}");
        }
    }
}
