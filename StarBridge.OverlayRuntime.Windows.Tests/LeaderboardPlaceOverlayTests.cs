namespace StarBridge.Desktop.Tests;

using System.Reflection;
using System.Windows;
using System.Windows.Threading;
using StarBridge.Core.Overlay;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;

/// <summary>From the sink's own entry to the slot the visor draws, and back to the rally underneath.</summary>
internal static class LeaderboardPlaceOverlayTests
{
    private const BindingFlags Fields = BindingFlags.Instance | BindingFlags.NonPublic;

    private static void Check(bool value, string name)
    {
        if (!value) throw new Exception("FAIL leaderboard place overlay: " + name);
        Console.WriteLine("PASS leaderboard place overlay: " + name);
    }

    private static T? Field<T>(object source, string name) where T : class =>
        source.GetType().GetField(name, Fields)!.GetValue(source) as T;

    internal static async Task Run()
    {
        Words();
        await Presented(overlayOpen: false);
        await Presented(overlayOpen: true);
    }

    private static LeaderboardPlaceBannerNotice Notice(SwiftTrack track = SwiftTrack.Tsg, int place = 8, Func<bool>? current = null) =>
        new(Guid.NewGuid(), track, place, 1122999, current ?? (static () => true));

    private static void Words()
    {
        foreach (var (track, language, title) in new[] {
            (SwiftTrack.Tsg, "zh-CN", "进入排行榜前 100 · 打击群·闪击"), (SwiftTrack.Tsg, "zh-TW", "進入排行榜前 100 · 打擊群·閃擊"),
            (SwiftTrack.Tsg, "en", "Top 100 · TSG · Blitz"),
            (SwiftTrack.Hyperion, "zh-CN", "进入排行榜前 100 · 海伯利安·疾行"), (SwiftTrack.Hyperion, "zh-Hant", "進入排行榜前 100 · 海伯利安·疾行"),
            (SwiftTrack.Hyperion, "en", "Top 100 · Hyperion: Swift"),
            (SwiftTrack.Orison, "zh-CN", "进入排行榜前 100 · 奥里森之围·驰援"), (SwiftTrack.Orison, "zh-TW", "進入排行榜前 100 · 奧里森之圍·馳援"),
            (SwiftTrack.Orison, "en", "Top 100 · Siege of Orison: Rapid Response") })
        {
            var slot = LeaderboardPlaceText.SlotFor(Notice(track), language);
            var (body, hint) = language switch
            {
                "en" => ("Rank 8", "Time 18 min 42 s"), "zh-CN" => ("第 8 名", "用时 18 分 42 秒"), _ => ("第 8 名", "用時 18 分 42 秒")
            };
            Check(slot.Title == title && slot.Body == body && slot.Hint == hint && slot.Place == 8, $"words {track} {language}");
            Check(language == "en" ? !slot.Title.Concat(slot.Body).Concat(slot.Hint).Any(c => c is >= '\u4e00' and <= '\u9fff')
                : !slot.Title.Concat(slot.Body).Concat(slot.Hint).Any(char.IsAsciiLetter), $"one language only {track} {language}");
        }
    }

    // What the window hands to the renderer right now, read on the runtime's control thread.
    private static async Task<(OverlayCompositionHudWindow? Window, int Place, string Title, string Body, bool Shown)> Slot(
        NativeInformationOverlayRuntime runtime, string field)
    {
        var dispatcher = Field<Dispatcher>(runtime, "_dispatcher")!;
        return await dispatcher.InvokeAsync(() =>
        {
            if (Field<OverlayCompositionHudWindow>(runtime, field) is not { } window) return ((OverlayCompositionHudWindow?)null, 0, "", "", false);
            var state = typeof(OverlayCompositionHudWindow).GetMethod("BuildFrameState", Fields)!.Invoke(window, [])!;
            object? Read(string name) => state.GetType().GetProperty(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic)!.GetValue(state);
            return (window, (int)Read("NoticeRankPlace")!, (string)Read("FleetNoticeTitle")!, (string)Read("FleetNotice")!, (bool)Read("ShowNotice")!);
        }).Task.WaitAsync(TimeSpan.FromSeconds(10));
    }

    private static async Task Until(Func<Task<bool>> done, string name)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        while (!await done())
        {
            if (clock.Elapsed > TimeSpan.FromSeconds(15)) throw new TimeoutException("FAIL leaderboard place overlay: " + name);
            await Task.Delay(50);
        }
        Console.WriteLine("PASS leaderboard place overlay: " + name);
    }

    private static async Task Presented(bool overlayOpen)
    {
        var where = overlayOpen ? "open overlay" : "standalone banner";
        var field = overlayOpen ? "_window" : "_rallyBanner";
        using var runtime = new NativeInformationOverlayRuntime(entitlementProvider: () => []);
        runtime.TestSurfaceBounds = new Rect(-30000, -30000, 800, 600);
        runtime.TestRallyGameForeground = true;
        // The notice module is off: a top-100 place has its own switch.
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor, ShowNotice = false,
            EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
            AutoOpenOverlayOnGameStart = false, AutoOpenOverlayOnGameForeground = false, AutoCloseOverlayOnGameBackground = false,
        };
        var workspace = new InformationOverlayRuntimeWorkspace(1, settings, [], "Alt+O", false, GameLogSessionSnapshot.Empty, "en");
        InformationOverlayRuntimeSnapshot? status = null;
        runtime.StateChanged += state => status = state;
        var opened = await runtime.ExecuteAsync(overlayOpen ? InformationOverlayRuntimeCommand.Open : InformationOverlayRuntimeCommand.Sync, workspace);
        if (OverlayTestGraphics.SkipIfUnsupported("leaderboard place: " + where, opened)) return;
        Check(opened.IsVisible == overlayOpen, where + ": fixture");
        ILeaderboardPlaceSink sink = runtime;

        runtime.TestRallyGameForeground = false;
        Check(!await sink.TryPresentAsync(Notice(), CancellationToken.None), where + ": nothing with the game in the background");
        runtime.TestRallyGameForeground = true;
        Check(!await sink.TryPresentAsync(Notice(current: static () => false), CancellationToken.None), where + ": nothing for another account");

        // alone
        var alone = Notice();
        var shown = await sink.TryPresentAsync(alone, CancellationToken.None);
        if (!shown && OverlayTestGraphics.SkipIfUnsupported("leaderboard place: " + where, status)) return;
        var slot = await Slot(runtime, field);
        Check(shown && slot is { Shown: true, Place: 8, Title: "Top 100 · TSG · Blitz", Body: "Rank 8" }, where + ": reaches the drawn slot");
        Check(!await sink.TryPresentAsync(Notice(place: 9), CancellationToken.None), where + ": a second one waits its turn");
        await Until(async () => await Slot(runtime, field) is { Place: 0 }, where + ": leaves by itself");
        if (!overlayOpen) Check((await Slot(runtime, field)).Window is null, where + ": the window goes with it");

        // over a rally
        var rally = new RallyBannerNotice(Guid.NewGuid(), "Fixture", DateTimeOffset.UtcNow.AddMinutes(5), "sourceOnly", static () => true);
        Check(await runtime.TryPresentAsync(rally, CancellationToken.None), where + ": rally shows");
        var under = await Slot(runtime, field);
        Check(under is { Shown: true, Place: 0, Title: "Fleet rally" }, where + ": rally holds the slot");
        Check(await sink.TryPresentAsync(Notice(SwiftTrack.Orison, 2), CancellationToken.None), where + ": cuts in over the rally");
        var over = await Slot(runtime, field);
        Check(over is { Place: 2, Body: "Rank 2" } && ReferenceEquals(over.Window, under.Window) &&
            (overlayOpen ? Field<OverlayCompositionHudWindow>(runtime, "_rallyBanner") is null : Field<OverlayCompositionHudWindow>(runtime, "_window") is null),
            where + ": in the rally's own window, no second one");
        await Until(async () => await Slot(runtime, field) is { Place: 0, Title: "Fleet rally" } back && ReferenceEquals(back.Window, under.Window),
            where + ": the rally is back in place");

        // the rally ends while a place is up: the place keeps its window
        Check(await sink.TryPresentAsync(Notice(place: 3), CancellationToken.None), where + ": again over the rally");
        runtime.Clear(rally.Id);
        Check(await Slot(runtime, field) is { Place: 3 }, where + ": the rally's end does not take it away");
        // account switch
        sink.Clear();
        Check(await Slot(runtime, field) is { Place: 0 }, where + ": an account switch clears it at once");

        // the game goes to the background: the next check of the game window takes it away
        Check(await sink.TryPresentAsync(Notice(), CancellationToken.None), where + ": shows again");
        runtime.TestRallyGameForeground = false;
        await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace);
        await Until(async () => await Slot(runtime, field) is { Place: 0 }, where + ": gone with the game in the background");
    }
}
