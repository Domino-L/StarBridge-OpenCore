using System.IO;
using System.Text.Json;
using StarBridge.HostRuntime.Overlay;
using StarBridge.Core.Events;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Presence;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private sealed class MarkupClock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-10-18T04:17:34.311Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class MarkupSink : ILocalGameOverlayEventSink
    {
        internal readonly System.Collections.Concurrent.ConcurrentBag<LocalGameOverlayNotice> Notices = [];
        public ValueTask<bool> TryPresentLocalGameEventAsync(LocalGameOverlayNotice notice, CancellationToken cancellation)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(true);
        }
    }

    private sealed record LegacyNotice(string Kind, DateTimeOffset CreatedAt, string? ContractTitle,
        int Count, string DisplayName, double? ElapsedSeconds, bool Joined, double? PreviousSeconds);

    internal static void GameMarkup()
    {
        const string hud = "<2026-10-18T04:17:34.311Z> [Notice] <SHUDEvent_OnNotification> Added notification " +
            "\"已接受合约：约里特卷宗：海伯利安项目<EM4>[蓝图]</EM4>: \" [58] to queue. New queue size: 1, " +
            "MissionId: [8db7ff56-42a9-479c-9597-1eb9d7da5090], ObjectiveId: [] [Team_CoreGameplayFeatures][Missions][Comms]";
        var accepted = new RegexLogEventParser().TryParse(hud)!;
        var clock = new MarkupClock();
        var sink = new MarkupSink();
        var notifier = new ContractJoinNotifier(clock);
        var root = Directory.CreateTempSubdirectory("sb-markup-");
        try
        {
            var store = new ContractCollaborationNotices(root.FullName, clock);
            var owner = new StarBridge.NativeBridge.BridgeAccountContext("test", "legacy", "synthetic-markup");
            notifier.Configure(store, sink);
            notifier.Enter(clock.Now.AddMinutes(-1));
            notifier.Observe(accepted, true, "self");
            notifier.Observe(accepted with { Type = FleetEventType.ContractPlayerJoined,
                Contract = accepted.Contract! with { PlayerId = "peer" } }, true, "self");
            clock.Now = clock.Now.AddSeconds(31);
            Task.WhenAll(notifier.Flush(owner, () => true)).GetAwaiter().GetResult();
            var path = store.FileFor(owner);
            var options = new JsonSerializerOptions(JsonSerializerDefaults.Web)
            {
                UnmappedMemberHandling = System.Text.Json.Serialization.JsonUnmappedMemberHandling.Disallow
            };
            var old = JsonSerializer.Deserialize<LegacyNotice[]>(File.ReadAllText(path), options)!;
            File.WriteAllText(path, JsonSerializer.Serialize(old, options));
            var rows = store.Read(owner);
            if (old.Length != 2 || rows.Length != 2 || rows.Any(r => r.ContractTitle != accepted.Contract!.Text))
                throw new Exception("Saved collaboration notices must retain only plain names.");
        }
        finally { root.Delete(true); }

        var settings = OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor,
            ShowEventNotifications = true, EventNotificationTypes = OverlayEventNotificationTypes.All,
            ContractEventTypes = OverlayContractEventTypes.All, EnableStartupTransition = false };
        using var window = Window(3, 2560, 1440, tweak: _ => settings);
        foreach (var notice in sink.Notices)
            if (!NativeInformationOverlayRuntime.TryQueueLocalGameEvent(notice, settings, true, "zh",
                new OverlayLocalEventDeliveryGate(), (type, title, detail, important, positive, current, local) =>
                    window.QueueGameEventNotification(type, title, detail, important, positive, current,
                        isDeviceLocal: local, contractMarkup: notice.ContractMarkup)))
                throw new Exception("Contract notice was filtered.");
        var scene = (OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!;
        var own = scene.Events.Single(e => e.TitleRuns != null);
        var shared = scene.Events.Single(e => e.DetailRuns != null);
        void Verify(string line, IReadOnlyList<(string Text, int? Emphasis)> parts)
        {
            if (string.Concat(parts.Select(r => r.Text)) != line ||
                parts.Single(r => r.Emphasis == 4).Text != "[蓝图]") throw new Exception(line);
        }
        Verify(own.Title, own.TitleRuns!);
        Verify(shared.Detail, shared.DetailRuns!);
        // Keep the full shared notice above, but fit both controls in the same static field.
        var fixture = AppearanceFixture() with { ShowTeam = false, ShowEvents = true };
        var settled = (AppearanceEvents[0] with { Title = "合约", Detail = "海伯利安 · [蓝图]" })
            .WithContract("海伯利安 · <EM4>[蓝图]</EM4>", OverlayEventNotificationTypes.Contracts);
        Verify(settled.Detail, settled.DetailRuns!);
        MarkupPixels(fixture, settled);
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        MarkupPixels(fixture with { Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate } }, settled);
#endif
    }

    private static void MarkupPixels(OverlayVisorScene scene, OverlayVisorEvent row)
    {
        using var surface = new AppearanceSurface();
        byte[] Frame(OverlayVisorEvent e)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory);
            surface.DrawSettled(renderer, scene with { Events = [e] });
            return Pixels(surface.Context, surface.Bitmap);
        }
        var plain = Frame(row with { DetailRuns = null });
        var marked = Frame(row);
        var prefix = Frame(row with { DetailRuns = [(row.Detail[..^4], 4), ("[蓝图]", null)] });
        var red = 0;
        var unchanged = 0;
        var changed = 0;
        var maxDelta = 0;
        for (int i = 0; i < marked.Length; i += 4)
        {
            bool Red(byte[] pixels) => pixels[i + 2] > 120 && pixels[i + 2] > 2 * pixels[i + 1] &&
                pixels[i + 2] > 2 * pixels[i];
            if (Red(plain)) continue;
            if (Red(prefix))
            {
                if (!plain.AsSpan(i, 4).SequenceEqual(marked.AsSpan(i, 4)))
                {
                    changed++;
                    for (int c = 0; c < 4; c++) maxDelta = Math.Max(maxDelta, Math.Abs(plain[i + c] - marked[i + c]));
                }
                unchanged++;
            }
            else if (Red(marked)) red++;
        }
        // The emphasized layout may round a glyph edge differently by one level; anything visible is a failure.
        if (maxDelta > 2) throw new Exception($"Non-emphasized detail pixels changed: {changed} pixels, max delta {maxDelta}.");
        if (red < 10 || unchanged < 20) throw new Exception($"Blueprint red={red}, plain prefix={unchanged}");
    }
}
