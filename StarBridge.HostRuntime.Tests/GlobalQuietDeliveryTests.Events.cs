using System.Security.Cryptography;
using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;
using System.Text.Json;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Tools;
using StarBridge.NativeBridge;

internal static partial class GlobalQuietDeliveryTests
{
    private static NotificationAudioBridgeDispatcher CreateAudio(Fixture fixture, AudioOutput output,
        AchievementCelebrationActivity? playback = null)
    {
        Directory.CreateDirectory(fixture.Root);
        var wave = NotificationAudioTests.Wave();
        string[] cues = [NotificationAudioCueIds.Soft, NotificationAudioCueIds.Action, NotificationAudioCueIds.Rally,
            NotificationAudioCueIds.Trade, NotificationAudioCueIds.Operation, NotificationAudioCueIds.Achievement];
        var assets = cues.Select((cueId, index) =>
        {
            var fileName = $"fixture-{index}.wav";
            File.WriteAllBytes(Path.Combine(fixture.Root, fileName), wave);
            return new { assetId = $"fixture-{index}", cueId, fileName, tier = "approved", priority = 320,
                sha256 = Convert.ToHexString(SHA256.HashData(wave)) };
        }).ToArray();
        File.WriteAllText(Path.Combine(fixture.Root, "cue-catalog.v1.json"), JsonSerializer.Serialize(new { schemaVersion = 1, assets }));
        new NotificationAudioSettingsStore(fixture.Root).Save(0, true, .5);
        return new NotificationAudioBridgeDispatcher(fixture.Root, NotificationAudioCatalog.Load(fixture.Root),
            output, () => 0, () => true, fixture.Time, celebration: playback, quiet: fixture.Quiet);
    }

    public static async Task AudioAndPreview()
    {
        using var fixture = new Fixture();
        var output = new AudioOutput();
        var playback = new AchievementCelebrationActivity();
        using var audio = CreateAudio(fixture, output, playback);

        var owner = new BridgeAccountContext("fixture", "fixture", "synthetic");
        var source = new CommunityNotificationSource("fixture", "Fixture", null, false, null, true, [],
            NotificationPolicyStore.Organization("fixture", Start.AddDays(-1)));
        var community = new CommunityNotificationNotice(owner, source, NotificationEventKind.OrganizationManagement, () => true);
        fixture.Quiet.SaveSettings(new("hours1"), [], true, 0);
        fixture.Quiet.TurnOn(new("untilOff"));
        Equal(false, audio.TryPlayTrade(false, () => true));
        Equal(false, audio.TryPlayCommunity(community));
        Equal(false, audio.TryPlayRally(() => true));
        Equal(false, audio.TryPlayExecHangar(() => true));
        Equal(false, audio.TryPlayAchievement(null, () => true));
        Equal(0, output.Plays);
        var request = BridgeEnvelope.Request("notificationAudio.preview", "preview", 0,
            new { schemaVersion = 1, cueId = NotificationAudioCueIds.Soft });
        Equal(true, (await audio.DispatchAsync(request)).Response.Payload.GetProperty("played").GetBoolean());
        Equal(1, output.Plays);

        fixture.Quiet.TurnOff();
        fixture.Time.Now = fixture.Time.Now.AddSeconds(2);
        Equal(true, audio.TryPlayRally(() => true));
        fixture.Time.Now = fixture.Time.Now.AddSeconds(2);
        Equal(true, audio.TryPlayTrade(false, () => true));
        fixture.Time.Now = fixture.Time.Now.AddSeconds(2);
        Equal(true, audio.TryPlayExecHangar(() => true));
        fixture.Time.Now = fixture.Time.Now.AddSeconds(2);
        Equal(true, audio.TryPlayCommunity(community));
        Equal(true, audio.TryPlayAchievement(null, () => true));
        Equal(6, output.Plays);
        audio.StopAchievement();

        playback.Report(true);
        Equal(false, audio.TryPlayTrade(false, () => true));
        fixture.Quiet.TurnOn(new("untilOff"));
        Equal("queued", (await audio.DispatchAsync(request)).Response.Payload.GetProperty("status").GetString());
        playback.Report(false);
        audio.DrainDeferred();
        Equal(7, output.Plays);
        fixture.Quiet.TurnOff();
        audio.DrainDeferred();
        Equal(7, output.Plays);
    }

    public static Task DeferredAudioDoesNotReplayAfterQuiet()
    {
        using var fixture = new Fixture();
        var output = new AudioOutput();
        var playback = new AchievementCelebrationActivity();
        using var audio = CreateAudio(fixture, output, playback);

        playback.Report(true);
        Equal(false, audio.TryPlayTrade(false, () => true));
        Equal(0, output.Plays);
        fixture.Quiet.TurnOn(new("untilOff"));
        fixture.Quiet.TurnOff();
        playback.Report(false);
        audio.DrainDeferred();
        Equal(0, output.Plays);

        playback.Report(true);
        Equal(false, audio.TryPlayTrade(false, () => true));
        playback.Report(false);
        audio.DrainDeferred();
        Equal(1, output.Plays);
        return Task.CompletedTask;
    }

    public static async Task FriendAndTradeDoNotReplay()
    {
        using var fixture = new Fixture();
        var sink = new DesktopSink();
        var audioCalls = 0;
        using var notifications = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1, () => true,
            desktop: sink, playTrade: (_, _) => { audioCalls++; return true; }, quiet: fixture.Quiet);
        Equal(true, notifications.MigrateWindowsCardsOn073(new(fixture.Root)));
        var owner = new BridgeAccountContext("fixture", "fixture", "synthetic");
        var summaries = new List<GlobalQuietSummarySnapshot>();
        fixture.Quiet.SummaryReady += summaries.Add;
        async Task ReadFriend(int second, char id)
        {
            var request = BridgeEnvelope.Request("notificationInbox.read", Guid.NewGuid().ToString("N"), 1,
                new { schemaVersion = 1 }, owner);
            await notifications.ObserveAsync(request, BridgeEnvelope.Response(request, new
            {
                schemaVersion = 1, updatedAt = Start.AddSeconds(second),
                items = new[] { new { eventKey = new string(id, 64), actionTarget = "friend_requests",
                    createdAt = Start.AddSeconds(second), read = false, isAvailable = true, title = "", body = "" } }
            }), default);
        }
        Task Trade(string id) => notifications.PresentTradeAsync(owner, 1,
            new(id, false, null, 4, "", "Fixture", "", ""), () => true);

        await ReadFriend(0, 'a');
        fixture.Quiet.TurnOn(new("untilOff"));
        await ReadFriend(1, 'b');
        await ReadFriend(2, 'b');
        await Trade("quiet");
        await Trade("quiet");
        Equal(0, sink.Notices.Count);
        Equal(0, audioCalls);
        fixture.Quiet.TurnOff();
        var summary = summaries.Single();
        Equal(1, summary.Counts[GlobalQuietSummaryKind.FriendRequest]);
        Equal(1, summary.Counts[GlobalQuietSummaryKind.Trade]);
        await ReadFriend(3, 'b');
        await Trade("quiet");
        Equal(0, sink.Notices.Count);
        await ReadFriend(4, 'c');
        await Trade("off");
        Equal(2, sink.Notices.Count);
        Equal(1, audioCalls);
    }

    public static async Task BusinessCards()
    {
        using var fixture = new Fixture();
        var sink = new DesktopSink();
        var owner = new BridgeAccountContext("fixture", "fixture", "synthetic");
        var identity = new GameIdentityNotificationPolicy("mismatch", "Fixture_A", "Fixture_B");
        using var notifications = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1, () => true,
            desktop: sink, time: fixture.Time, gameIdentityPolicy: (_, _) => Task.FromResult(identity),
            canNotifyGameIdentity: () => true, isGameIdentityCurrent: (_, expected) => expected == identity, quiet: fixture.Quiet);
        Equal(true, notifications.MigrateWindowsCardsOn073(new(fixture.Root)));
        var saved = await notifications.DispatchAsync(BridgeEnvelope.Request("notificationSettings.save", "event-settings", 1,
            new { schemaVersion = 1, expectedRevision = 1, inAppEnabled = true, windowsEnabled = true,
                position = "bottomRight", preview = "sourceOnly", eventRemindersEnabled = true }));
        Equal(BridgeResponseStatuses.Ok, saved.Response.Status);
        var summaries = new List<GlobalQuietSummarySnapshot>();
        fixture.Quiet.SummaryReady += summaries.Add;
        var policyKey = NotificationPolicyStore.Organization("fixture", Start.AddDays(-1));
        var officialKey = NotificationPolicyStore.OfficialFleet("officialFleet:1");
        var organization = new CommunityNotificationSource("fixture", "Fixture", Start.AddDays(-1), true,
            new(1, 1, true, Start, Start, "Fixture", "@you"), true, [], policyKey);
        var fleet = organization with { PolicyKey = officialKey, JoinedAt = null, ManagementAvailable = false,
            SourceKind = OrganizationNotificationSourceKind.OfficialFleet };
        async Task Identity() => await notifications.DispatchAsync(BridgeEnvelope.Request("gameIdentity.notifyMismatch",
            Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 }, owner));
        Task Activity(bool schedule) => notifications.PresentActivityReminderAsync(
            new(new(new("organization", "fixture", schedule ? "event" : "poll", schedule), Start.AddMinutes(30),
                0, TimeSpan.FromMinutes(30), true, Title: "Fixture"), () => true), default);
        ValueTask<string> Hangar() => notifications.PresentExecHangarAsync(
            new([new(Start, Start, "open", true)], () => true), () => true, default);

        fixture.Quiet.TurnOn(new("untilOff"));
        await notifications.PresentCommunityAsync(new(owner, organization, NotificationEventKind.OrganizationChat, () => true), default);
        await notifications.PresentCommunityAsync(new(owner, fleet, NotificationEventKind.OrganizationChat, () => true), default);
        await Activity(false);
        await Activity(true);
        Equal("doNotDisturb", await Hangar());
        await Identity();
        await Identity();
        Equal(0, sink.Notices.Count);

        fixture.Quiet.TurnOff();
        var summary = summaries.Single();
        Equal(2, summary.Counts[GlobalQuietSummaryKind.Community]);
        Equal(2, summary.Counts[GlobalQuietSummaryKind.Activity]);
        Equal(1, summary.Counts[GlobalQuietSummaryKind.GameIdentity]);
        Equal(1, summary.Counts[GlobalQuietSummaryKind.Hangar]);
        await Identity();
        Equal(0, sink.Notices.Count);
        identity = new("mismatch", "Fixture_A", "Fixture_C");
        await Identity();
        await notifications.PresentCommunityAsync(new(owner, organization, NotificationEventKind.OrganizationManagement, () => true), default);
        await Activity(false);
        await Activity(true);
        await Hangar();
        Equal(5, sink.Notices.Count);
    }

    public static async Task PresenceKeepsItsBaseline()
    {
        using var fixture = new Fixture();
        var sink = new DesktopSink();
        var store = new PlayerActivityPreferencesStore(fixture.Root);
        store.Save(new(Enabled: true, Scope: 4), store.Read().Revision);
        using var runtime = new PlayerActivityRuntime(fixture.Root, () => 1, sink, () => new(true, true, false, false),
            quiet: fixture.Quiet);
        long sequence = 0;
        Task Observe(string first, string second) => runtime.ObserveAsync(new(1, "fixture", "friends", "friends",
            ++sequence, true, [new("first", "First", "First", first, false, true),
                new("second", "Second", "Second", second, false, true)], () => true));

        await Observe("offline", "offline");
        fixture.Quiet.TurnOn(new("untilOff"));
        await Observe("online", "offline");
        await Observe("online", "offline");
        Equal(0, sink.Notices.Count);
        fixture.Quiet.TurnOff();
        await Observe("online", "offline");
        Equal(0, sink.Notices.Count);
        await Observe("online", "online");
        Equal("Online", sink.Notices.Single().Activity!.Kind);
    }

    public static Task AchievementReceiptsAreConsumed()
    {
        using var fixture = new Fixture();
        var summaries = new List<GlobalQuietSummarySnapshot>();
        fixture.Quiet.SummaryReady += summaries.Add;
        var accepted = false;
        var completed = 0;
        var quietAward = new AchievementCelebration(ScmAchievementPresentation.SummaryId, Start, 0, () => true)
        {
            SummaryCount = 3,
            Acceptance = new(() =>
            {
                if (accepted) return false;
                accepted = true;
                return true;
            }),
            Presented = () => completed++
        };

        fixture.Quiet.TurnOn(new("untilOff"));
        Equal(false, quietAward.TryAdmitPlayback(fixture.Quiet));
        Equal(false, quietAward.TryAdmitPlayback(fixture.Quiet));
        Equal(1, completed);
        fixture.Quiet.TurnOff();
        Equal(3, summaries.Single().Counts[GlobalQuietSummaryKind.Achievement]);
        Equal(false, quietAward.TryAdmitPlayback(fixture.Quiet));
        var normalAward = new AchievementCelebration(FirstEntryAchievementPolicy.Id, Start, 0, () => true)
        {
            Presented = () => completed++
        };
        Equal(true, normalAward.TryAdmitPlayback(fixture.Quiet));
        Equal(1, completed);
        normalAward.MarkPresented();
        Equal(2, completed);
        return Task.CompletedTask;
    }

    private sealed class AudioOutput : INotificationAudioOutput
    {
        internal int Plays { get; private set; }
        public bool TryPlay(byte[] wave) { Plays++; return true; }
        public void Stop() { }
        public void Dispose() { }
    }
}
