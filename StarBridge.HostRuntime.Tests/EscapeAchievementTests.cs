using StarBridge.Core.Events;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static partial class CityAchievementTests
{
    internal static async Task EscapeRun()
    {
        static string Added(string text, int number) =>
            Stamp + $"[Notice] <SHUDEvent_OnNotification> Added notification \"{text}\" [{number:D4}] to queue. New queue size: 1\n";
        static string Injury(string part, int number) =>
            Added($"Severe Injury Detected - {part} - Tier 1 Treatment Required : ", number);
        const string heal = Stamp + "[Notice] <MED BED HEAL> Actor: Pilot_A (Non-Authoritative CLIENT: Pilot_A) | " +
            "[CEntityComponentMedBed::HandleComponentEvent:861] | -> Perform surgery event Success, " +
            "med bed name: SyntheticBed, vehicle name: none, head: true   torso: true leftArm: true " +
            "rightArm: false leftLeg: false rightLeg: false [Team_ActorFeatures][Actor]\n";
        var two = Injury("Head", 1) + Injury("Torso", 2);
        var three = two + Injury("Left arm", 3);
        var line = three + heal;
        var partial = heal.Replace("leftArm: true", "leftArm: false");
        var all = heal.Replace("false", "true");
        var extra = Injury("Right arm", 4) + Injury("Right leg", 5);
        var chinese = Added("检测到重度伤势 - 头部 - 需要接受 1 级治疗： ", 1) +
            Added("检测到重度伤势-躯干-需要接受1级治疗:", 2) +
            Added("检测到重度伤势 - 左臂 - 需要接受  1  级治疗: ", 3);
        // Traditional spellings inferred, not verified on a real client.
        var traditional = chinese.Replace("检测到重度伤势", "檢測到重度傷勢").Replace("级治疗", "級治療")
            .Replace("头部", "頭部").Replace("躯干", "軀幹");
        static void Feed(GameLogSessionTracker tracker, string rows, bool live = true)
        {
            foreach (var row in rows.Split('\n', StringSplitOptions.RemoveEmptyEntries))
                tracker.Observe(row, live);
        }
        void Check(string label, string rows, int expected, string? boundary = null)
        {
            var tracker = new GameLogSessionTracker();
            var count = 0;
            tracker.NarrowEscape += handle => { Require(handle == "Pilot_A", label); count++; };
            if (boundary == "unknown") Feed(tracker, Join + line);
            Feed(tracker, Identity + Join);
            if (boundary == "history") Feed(tracker, line, false);
            if (boundary == "reset") { Feed(tracker, three); tracker.Reset(); Feed(tracker, Identity + Join); }
            if (boundary is "death" or "respawn")
            {
                Feed(tracker, three);
                tracker.EventParser = _ => new(boundary == "death" ? FleetEventType.PlayerDied :
                    FleetEventType.PlayerRespawned, "LocalPlayer");
                tracker.Observe(Stamp + "synthetic life event", true);
                tracker.EventParser = null;
            }
            Feed(tracker, rows);
            Require(count == expected, label);
        }
        Check("English", line, 1);
        Check("Chinese", chinese + heal, 1);
        Check("Traditional inferred", traditional + heal, 1);
        Check("two injuries", two + all, 0);
        Check("two then one", three + partial + heal, 0);
        Check("remaining arm retained", three + partial + extra + all, 1);
        Check("other actor ignored", three + heal.Replace("Actor: Pilot_A", "Actor: SyntheticPilot") + heal, 1);
        Check("other actor alone", three + heal.Replace("Actor: Pilot_A", "Actor: SyntheticPilot"), 0);
        Check("duplicates", two + Injury("Left arm", 1) + Injury("Head", 3) +
            string.Concat(new[] { "UpdateNotificationItem", "queue dump", "Action: Next", "Action: StartFade", "Action: Remove" }
                .Select(action => Injury("Left arm", 4).Replace("Added notification", action))) + heal, 0);
        Check("same ids cannot revive treated injuries", line + line, 1);
        Check("fresh incidents", line + extra + Injury("Left leg", 6) + all, 2);
        Check("lower tiers", two + Added("Moderate Injury Detected - Left arm - Tier 2 Treatment Required : ", 3) +
            Added("检测到轻度伤势 - 右腿 - 需要接受 3 级治疗: ", 4) + all, 0);
        Check("out of order and incomplete", heal + two + Injury("Left arm", 3)[..^18] + "\n" + heal +
            Injury("Left arm", 4) + heal[..^22] + "\n", 0);
        Check("partial surgery and failure", three + heal[..^22] + "\n" + heal.Replace("Success", "Failed"), 0);
        Check("different shard", three + Join.Replace("123]", "456]") + heal, 0);
        Check("same handle relogin", three + Identity + heal, 0);
        Check("same shard", three + Join + heal, 1);
        Check("disconnect", three + Stamp + "<Channel Disconnection> gamerules=\"SC_Default\" reason=\"Player requested disconnect\"\n" + Join + heal, 0);
        foreach (var boundary in new[] { "unknown", "death", "respawn", "reset", "history" })
            Check(boundary, heal, 0, boundary);

        const string id = "journey-narrow-escape";
        try
        {
            new CityAchievementReceipt(1, new() { [id] = Now }, [id]).Validate();
            throw new Exception("city endpoint admitted escape grant");
        }
        catch (InvalidDataException) { }
        try
        {
            EscapeObservation.ValidateReceipt(new(1, new() { ["first-entry"] = Now }, true));
            throw new Exception("missing escape confirmation admitted");
        }
        catch (InvalidDataException) { }
        using var h = new Harness(history: line);
        var store = new EscapeAchievementOutbox(h.Root);
        var clock = new Clock();
        var other = Owner with { Subject = "synthetic-other" };
        EscapeAchievementOutbox.State Read(BridgeAccountContext owner)
        {
            using var lease = store.Open(owner);
            return lease.Read();
        }
        var publications = 0;
        AchievementRuntime Create() => new(new(h.Root), h.Remote, () => h.Current, () => null,
            _ => { }, clock, false, escapeStore: store, confirmed: (_, _, _) => publications++,
            seriesEarned: (_, id, rank, _) => { Require(rank == 0, "single award"); h.Celebrated.Add(id); });
        using (var first = Create())
        {
            h.Game.NarrowEscape += first.ObserveEscape;
            h.Select();
            h.Game.Sample();
            Require(Read(Owner).Pending is null, "history ignored");
            h.Append(heal);
            Require(Read(Owner).Pending is null, "historical injuries ignored");
            h.Append(line + line);
            Require(Read(Owner).Pending?.IsValid == true && Read(other).Pending is null, "durable independent evidence");
            h.Game.NarrowEscape -= first.ObserveEscape;
        }

        using (var initial = Create())
        {
            h.Current = (other, 2);
            initial.ObserveEscape(new(Owner, 1, Read(Owner).Pending!));
            await initial.TickAsync();
            Require(h.Remote.EscapeReports == 0 && Read(other).Pending is null, "account isolation");
            h.Current = (Owner, 3);
            h.Remote.EscapeFailure = new HttpRequestException("synthetic", null, System.Net.HttpStatusCode.NotFound);
            await initial.TickAsync();
            await initial.TickAsync(force: true);
            Require(h.Remote.EscapeReports == 1 && h.Remote.Reads == 3 && publications == 3 && h.Celebrated.Count == 0 &&
                Read(Owner).Pending is not null, "404 retains evidence without blocking reads");
        }
        using var retry = Create();
        await retry.TickAsync(force: true);
        Require(h.Remote.EscapeReports == 1, "restart honors persisted deadline");
        h.Current = (other, 4);
        retry.ObserveEscape(new(other, 4, Read(Owner).Pending!));
        h.Remote.EscapeFailure = new InvalidDataException("invalid receipt");
        await retry.TickAsync();
        Require(Read(other).Backoff is { Failures: 1, Kind: EscapeAchievementOutbox.Rejection.Protocol } protocol &&
            protocol.NextAttemptUtc == clock.UtcNow.AddSeconds(300), "independent protocol rejection");
        h.Current = (Owner, 5);
        int[] delays = [4, 8, 16, 30, 60, 120, 240, 300, 300];
        for (int i = 0; i < delays.Length; i++)
        {
            Require(Read(Owner) is { Pending: not null, Backoff: { Kind: EscapeAchievementOutbox.Rejection.MissingEndpoint } backoff } &&
                backoff.Failures == i + 1 && backoff.NextAttemptUtc == clock.UtcNow.AddSeconds(delays[i]), "endpoint deadline");
            clock.Advance(delays[i] - 1);
            await retry.TickAsync(force: true);
            Require(h.Remote.EscapeReports == i + 2, "force respects deadline after account switch");
            clock.Advance(1);
            if (i == delays.Length - 1) break;
            h.Remote.EscapeFailure = new HttpRequestException("synthetic", null, i % 2 == 0 ?
                System.Net.HttpStatusCode.MethodNotAllowed : System.Net.HttpStatusCode.NotFound);
            await retry.TickAsync();
        }
        var reports = h.Remote.EscapeReports;
        h.Remote.EscapeFailure = new IOException("synthetic outage");
        await retry.TickAsync();
        h.Remote.EscapeFailure = null;
        clock.Advance(29);
        await retry.TickAsync(force: true);
        Require(h.Remote.EscapeReports == reports + 1, "transient backoff");
        clock.Advance(1);
        await retry.TickAsync();
        Require(Read(Owner) is { Confirmed: true, Pending: null, Backoff: null } &&
            h.Celebrated.SequenceEqual(new[] { "journey-narrow-escape" }), "confirmed once");
        var observation = new EscapeObservation(1, FirstEntryObservation.HashHandle("Pilot_A"), "medbed-t1x3");
        retry.ObserveEscape(new(Owner, 5, observation));
        await retry.TickAsync(force: true);
        Require(h.Remote.EscapeReports == reports + 2 && Read(Owner).Pending is null, "confirmed deduplication");
        h.Current = (other, 6);
        h.Remote.AlreadyEarned = true;
        retry.ObserveEscape(new(other, 6, observation));
        await retry.TickAsync();
        Require(Read(other).Confirmed && h.Celebrated.Count == 1, "duplicate receipt is silent");

        using var mismatch = new Harness { Expected = "Other_Pilot" };
        var seen = false;
        mismatch.Game.NarrowEscape += _ => seen = true;
        mismatch.Select();
        mismatch.Game.Sample();
        mismatch.Append(line);
        Require(!seen, "unverified patient ignored");
    }
}
