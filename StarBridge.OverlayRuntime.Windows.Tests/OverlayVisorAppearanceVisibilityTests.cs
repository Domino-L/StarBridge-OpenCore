using System.Diagnostics;
using System.IO;
using System.Windows.Threading;
using StarBridge.Core.Overlay;
using StarBridge.Core.Presence;
using Color = System.Windows.Media.Color;
using NativeHideReason = StarBridge.Desktop.OverlayCompositionHudWindow.NativeHideReason;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private static OverlayVisorScene VisibilityFixture(OverlayVisorScene scene) => scene with
    {
        ModuleMotion = true, ShowTeam = true, ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..1],
        ShowChat = true, ChatPlaced = true, ShowNotice = true, DirectMessage = null,
    };

    private static OverlayVisorScene VisibilityModule(OverlayVisorScene scene, string id, bool shown) => scene with
    {
        ShowTeam = id == "team" && shown, ShowEvents = id == "events" && shown, EventsPlaced = id == "events",
        ShowChat = id == "chat" && shown, ChatPlaced = id == "chat", ShowNotice = false,
    };

    private static (int X0, int Y0, int X1, int Y1) VisibilityFrameArea => (0, 0, AppearanceWidth, AppearanceHeight);

    private static void CheckAppearanceVisibility(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        var full = VisibilityFixture(alternate);
        foreach (var id in new[] { "team", "events", "chat" })
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = id };
            var off = VisibilityModule(full, id, false);
            var on = VisibilityModule(full, id, true);
            var empty = AppearanceFrame(surface, renderer, off, 1);
            var start = AppearanceFrame(surface, renderer, on, 2);
            var beam = AppearanceFrame(surface, renderer, on, 2.08);
            var group = AppearanceLayer(renderer, id);
            var layerOpacity = ((Vortice.Direct2D1.Effects.Opacity)Get(group, "Fade")!).Value;
            RequireAppearance(start.AsSpan().SequenceEqual(empty) && !beam.AsSpan().SequenceEqual(empty) &&
                (OverlayVisorModuleMotion)Get(group, "Motion")! == OverlayVisorModuleMotion.None && layerOpacity > 0,
                $"{id} appears with a separate beam and without a layer fade or frame beam");
            var panel = AppearanceFrame(surface, renderer, on, 2.30);
            RequireAppearance(renderer.GroupMotionBusy && !panel.AsSpan().SequenceEqual(beam), $"{id} follows the beam with the opening chain");

            // Same render time on either side of each switch: compare the rendered pose before any progress.
            var firstFold = AppearanceFrame(surface, renderer, off, 2.30);
            RequireAppearance(firstFold.AsSpan().SequenceEqual(panel), $"{id} begins to fold at its current pose");
            var folded = AppearanceFrame(surface, renderer, off, 2.34);
            var reopened = AppearanceFrame(surface, renderer, on, 2.34);
            RequireAppearance(AppearanceAreaDiffShare(folded, reopened, VisibilityFrameArea) < 0.001f,
                $"{id} reopens from its partially folded pose");

            var settled = AppearanceFrame(surface, renderer, on, 3.1);
            using var fresh = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = id };
            var baseline = AppearanceFrame(surface, fresh, on, 3.1);
            RequireAppearance(!renderer.Animating(3.1) && settled.AsSpan().SequenceEqual(baseline),
                $"{id} settles to its original pixels and requests zero frames");
        }

        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = "events" })
        {
            var on = VisibilityModule(full, "events", true);
            surface.Draw(renderer, VisibilityModule(full, "events", false), 1);
            surface.Draw(renderer, on, 2);
            string Signature() => (string)Get(AppearanceLayer(renderer, "events"), "Signature")!;
            var waiting = Signature();
            surface.Draw(renderer, on, 2.219);
            RequireAppearance(Signature() == waiting, "first event holds its initial pose before the panel opens at 0.22 s");
            surface.Draw(renderer, on, 2.24);
            RequireAppearance(Signature() != waiting, "first event starts its own timeline as the panel opens");
            var entering = Signature();
            var hiding = on with { HideAt = 2.24 };
            surface.Draw(renderer, hiding, 2.24);
            surface.Draw(renderer, hiding, 2.3);
            var restoring = hiding with { RestoreAt = 2.31 };
            surface.Draw(renderer, restoring, 2.31);
            RequireAppearance(Signature() == entering, "restoring resumes the first event at the same progress");
            surface.Draw(renderer, restoring, 2.35);
            RequireAppearance(Signature() != entering, "the first event continues after restore");
        }

        foreach (var look in new[] { VisibilityFixture(scene), full })
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.Draw(renderer, look, 1);
            var settled = AppearanceFrame(surface, renderer, look, 4);
            var hide = look with { HideAt = 5 };
            var hideStart = AppearanceFrame(surface, renderer, hide, 5);
            var folded = AppearanceFrame(surface, renderer, hide, 5.11);
            var reverse = hide with { RestoreAt = 5.11 };
            var turning = AppearanceFrame(surface, renderer, reverse, 5.11);
            var restoring = AppearanceFrame(surface, renderer, reverse, 5.19);
            var foldingAgain = AppearanceFrame(surface, renderer, reverse with { HideAt = 5.19 }, 5.19);
            var restored = AppearanceFrame(surface, renderer, reverse with { HideAt = 5.19, RestoreAt = 5.55 }, 6);
            RequireAppearance(settled.AsSpan().SequenceEqual(hideStart) && settled.AsSpan().SequenceEqual(restored),
                $"{look.Style.Appearance}: temporary visibility preserves the settled pixels");
            RequireAppearance(AppearanceAreaDiffShare(folded, turning, VisibilityFrameArea) < 0.001f &&
                AppearanceAreaDiffShare(restoring, foldingAgain, VisibilityFrameArea) < 0.001f,
                $"{look.Style.Appearance}: both direction changes preserve the previous pose");
            RequireAppearance((look.Style.Appearance == OverlayVisorAppearance.Default) == folded.AsSpan().SequenceEqual(settled) &&
                !renderer.Animating(6), $"{look.Style.Appearance}: only the alternate folds and the restored frame is idle");
        }

        using (var plain = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        using (var stamped = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            var opening = VisibilityFixture(scene) with { OpenAt = 4 };
            var expected = AppearanceFrame(surface, plain, opening, 4.42);
            var actual = AppearanceFrame(surface, stamped, opening with { HideAt = 4.2, RestoreAt = 4.3 }, 4.42);
            RequireAppearance(expected.AsSpan().SequenceEqual(actual), "default visor opening ignores the temporary visibility timestamps");
        }

        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = "top" })
        {
            var band = AppearanceBandScene(full) with { NoticeExpiresAt = AppearanceTime.AddMinutes(27) };
            surface.Draw(renderer, band, 1);
            var baseline = AppearanceFrame(surface, renderer, band, 4);
            surface.Draw(renderer, band with { HideAt = 5 }, 5);
            var hidden = AppearanceFrame(surface, renderer, band with { HideAt = 5 }, 5.25);
            var restore = band with { HideAt = 5, RestoreAt = 6 };
            var standaloneOwnsBand = AppearanceFrame(surface, renderer, restore with { ShowNotice = false }, 6);
            var handoff = AppearanceFrame(surface, renderer, restore, 6.7);
            RequireAppearance(hidden.AsSpan().SequenceEqual(standaloneOwnsBand) && hidden.AsSpan().SequenceEqual(handoff),
                "the old rally layer stays absent until the returning banner starts at its brackets");
            var settled = AppearanceFrame(surface, renderer, restore, 7.1);
            RequireAppearance(!renderer.GroupMotionBusy && baseline.AsSpan().SequenceEqual(settled),
                "the returning rally does not replay its usual appearance after recovery");
        }

    }

    private static void CheckAppearanceVisibilityWindows()
    {
        RunVisorCheck("default visibility", () => CheckAppearanceVisibilityWindow(null, true, "default"));
        RunVisorCheck("system motion disabled", () =>
            CheckAppearanceVisibilityWindow(OverlayVisorAppearance.Alternate, false, "module motion disabled by system policy"));
        RunVisorCheck("frame rate off", () =>
            CheckAppearanceVisibilityWindow(OverlayVisorAppearance.Alternate, true, "overlay frame rate off", OverlayAnimationFrameRate.Off));
        foreach (var scenario in new[] { "normal", "reverse", "deadline", "destroy", "close" })
            RunVisorCheck(scenario, () => CheckAppearanceVisibilityWindow(OverlayVisorAppearance.Alternate, true, scenario));
        RunVisorCheck("blocked before hide", () => CheckBlockedVisibilityWindow(blockBeforeHide: true));
        RunVisorCheck("blocked during fold", () => CheckBlockedVisibilityWindow(blockBeforeHide: false));
        RunVisorCheck("rally handoff", CheckVisibilityRallyHandoff);
        RunVisorCheck("hidden first event after fold", () => CheckHiddenFirstEvent(deadlineFirst: false));
        RunVisorCheck("hidden first event after deadline", () => CheckHiddenFirstEvent(deadlineFirst: true));
        RunVisorCheck("retained scene announcement", CheckRetainedSceneAnnouncement);
        RunVisorCheck("native timer pause and resume", CheckNativeVisibilityTimers);
        RunVisorCheck("restore-only visibility", CheckRestoreOnlyVisibility);
    }

    private static void CheckAppearanceVisibilityWindow(OverlayVisorAppearance? look, bool motion, string scenario,
        OverlayAnimationFrameRate frameRate = OverlayAnimationFrameRate.Fps60)
    {
        using var window = Window(3, 960, 540, tweak: s => s with
        {
            EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
            AnimationFrameRate = frameRate,
        });
        var dispatcher = ShowVisibilityFixture(window, look, motion);
        window.SetVisible(false);
        RequireAppearance(!window.IsVisible, $"{scenario}: logical visibility changes immediately");
        var observed = dispatcher.Invoke(() =>
        {
            if (scenario != "normal") ((OverlayFrameScheduler)Get(window, "_frameScheduler")!).Stop();
            return (Pending: HasPendingVisorHide(window),
                Visible: window.NativeWindowIsVisible, Hides: window.VisibilityHideCalls);
        }, DispatcherPriority.Send);
        if (look is null || !motion || frameRate == OverlayAnimationFrameRate.Off)
        {
            (VisibilityField(window, "_nativeWindowDispatcher") as Dispatcher)?.Invoke(() => { }, DispatcherPriority.Send);
            RequireAppearance(!observed.Pending && !window.NativeWindowIsVisible && window.VisibilityHideCalls == 1 &&
                VisibilityField(window, "_visorHideDeadlineTimer") is null, $"{scenario}: native hide completes at Send priority");
            window.SetVisible(true);
            dispatcher.Invoke(() => { }, DispatcherPriority.Background);
            RequireAppearance(SpinWait.SpinUntil(() => window.NativeWindowIsVisible, 1000) &&
                double.IsNegativeInfinity((double)Get(window, "_visorRestoreAt")!),
                $"{scenario}: the HWND returns without starting a visibility animation");
            return;
        }
        RequireAppearance(observed.Visible && observed.Hides == 0 && observed.Pending,
            $"{scenario}: the native window stays shown while the fold is pending");
        if (scenario == "reverse")
        {
            window.SetVisible(true);
            dispatcher.Invoke(() => { }, DispatcherPriority.Background);
            ((Dispatcher)VisibilityField(window, "_nativeWindowDispatcher")!).Invoke(() => { }, DispatcherPriority.Send);
            RequireAppearance(window.IsVisible && window.NativeWindowIsVisible &&
                !HasPendingVisorHide(window) &&
                VisibilityField(window, "_visorHideDeadlineTimer") is null, "restore cancels the pending native hide");
            Thread.Sleep(510);
            RequireAppearance(window.NativeWindowIsVisible && window.VisibilityHideCalls == 0, "cancelled deadline never hides the restored window");
        }
        else if (scenario is "destroy" or "close")
        {
            if (scenario == "destroy") window.Dispose(); else window.Close();
            RequireAppearance(SpinWait.SpinUntil(() => !window.NativeWindowIsVisible && VisibilityField(window, "_visorHideDeadlineTimer") is null &&
                window.VisibilityHideCalls == 1, 1000),
                $"{scenario}: native window and pending hide timer are gone");
        }
        else
        {
            RequireNativeHide(window, scenario == "normal" ? NativeHideReason.FoldCompleted : NativeHideReason.Deadline, scenario);
            RequireAppearance(SpinWait.SpinUntil(() => VisibilityField(window, "_visorHideDeadlineTimer") is null &&
                window.VisibilityHideCalls == 1, 100), $"{scenario}: one native hide retires the deadline");
        }
    }

    private static object? VisibilityField(OverlayCompositionHudWindow window, string field) =>
        window.GetType().GetField(field, All)!.GetValue(window);

    private static bool HasPendingVisorHide(OverlayCompositionHudWindow window) =>
        (int)VisibilityField(window, "_visorHideVersion")! != 0;

    private static bool VisibilitySchedulerActive(OverlayCompositionHudWindow window) =>
        (int)Get(Get(window, "_frameScheduler")!, "_active")! != 0;

    private static void CheckDefaultRapidVisibility()
    {
        using var window = Window(3, 960, 540, tweak: s => s with { AnimationFrameRate = OverlayAnimationFrameRate.Off });
        var dispatcher = ShowVisibilityFixture(window, look: null);
        window.SetVisible(false);
        dispatcher.Invoke(() => { }, DispatcherPriority.Background);
        RequireAppearance(!window.NativeWindowIsVisible, "default rapid visibility starts with the HWND hidden");
        var before = dispatcher.Invoke(() =>
        {
            var draws = (int)Get(window, "_drawFrameCalls")!;
            window.SetVisible(true);
            window.SetVisible(false);
            window.SetVisible(true);
            return draws;
        }, DispatcherPriority.Send);
        dispatcher.Invoke(() =>
        {
            // The baseline skips the hide at Send priority and both Render-priority shows draw.
            RequireAppearance(window.NativeWindowIsVisible && window.VisibilityHideCalls == 1 &&
                (int)Get(window, "_drawFrameCalls")! - before == 2,
                "default rapid show/hide/show presents the same two frames as the baseline");
        }, DispatcherPriority.Background);
    }

    private static void CheckMixedChatColorRefresh()
    {
        var owner = Dispatcher.CurrentDispatcher;
        var now = DateTimeOffset.UtcNow;
        var scene = new OverlaySceneSnapshot([], true, new(OverlayScenePreference.Auto, OverlaySceneKind.Community,
            "", false, ChatChannelId: OverlayViewModel.MultiChatChannel));
        var command = new OverlayCommandState(null, null, null, null, null, null);
        OverlayModulePresentation Modules(Color first)
        {
            var rowSources = new Dictionary<string, OverlayChatRowSource>
            {
                ["a"] = new("Alpha", first),
                ["b"] = new("Bravo", OverlayChatSourcePalette.Green)
            };
            var messages = rowSources.Select(pair => new OverlayChatMessage(1, OverlayViewModel.MultiChatChannel,
                pair.Value.Label!, "", "Ready", now, false, false, "", pair.Value.Label, pair.Key)
                { SourceColor = pair.Value.Color }).ToArray();
            var empty = new OverlayModuleScene(scene, command, [], null, false, null);
            return new(empty, empty, empty, empty with
            {
                Chat = messages, Available = true, Identity = "mixed", ChatSourceKeys = ["a", "b"], ChatRowSources = rowSources
            }, empty, "fixture");
        }
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Visor, EnableStartupTransition = false, AnimationFrameRate = OverlayAnimationFrameRate.Off,
            ShowNotice = false, ShowSquads = false, ShowMission = false, ShowMembers = false, ShowEventNotifications = false,
            ShowChat = true, ChatDisplayMode = OverlayChatDisplayMode.MessageList
        };
        var initial = Modules(OverlayChatSourcePalette.Blue);
        var layout = OverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload).ToArray();
        var bounds = new System.Windows.Rect(0, 0, 960, 540);
        var roster = new OverlayAuthorizedRoster([]);
        var selection = OverlayRosterSelectionSettings.Default;
        var transition = OverlayStartupTransitionContext.ForLanguage("en");
        using var window = new OverlayCompositionHudWindow(roster, initial.Chat.Chat, layout, settings, selection,
            "en", true, command, PlayerPresenceKind.InGame, "", bounds, transition, scene.Context, 1, initial);
        var render = ShowVisibilityFixture(window, look: null, motion: false);
        (int Chat, int Frames) Counts()
        {
            owner.Invoke(() => { }, DispatcherPriority.Background);
            return render.Invoke(() =>
            {
                var renderer = (OverlayVisorRenderer)Get(window, "_visorRenderer")!;
                return (renderer.ChatRedraws, (int)Get(window, "_committedFrameCount")!);
            }, DispatcherPriority.Background);
        }
        RequireAppearance(SpinWait.SpinUntil(() => window.FirstFrameCommitted && window.NativeWindowIsVisible, 3000),
            "the mixed-chat HWND has presented its first frame");
        var before = Counts();
        Thread.Sleep(180);
        RequireAppearance(before.Chat > 0 && Counts() == before, "the mixed-chat window is visible and settled before recoloring");
        var recolored = Modules(OverlayChatSourcePalette.Purple);
        window.RefreshWithDpi(roster, recolored.Chat.Chat, layout, settings, selection, "en", true, command,
            PlayerPresenceKind.InGame, "", bounds, transition, scene.Context, 1, recolored);
        var after = Counts();
        RequireAppearance(after.Chat == before.Chat + 1, "a color-only refresh redraws the visor chat layer once");
        RequireAppearance(after.Frames == before.Frames + 1, "a color-only refresh commits one whole-window frame");
        Thread.Sleep(180);
        RequireAppearance(Counts() == after, "the settled recolor schedules no additional redraw or frame");
    }

    private static void CheckRestoreOnlyVisibility()
    {
        using var window = Window(3, 960, 540);
        window.VisorFoldBeforeHideOverride = false;
        var dispatcher = ShowVisibilityFixture(window);
        var hidden = dispatcher.Invoke(() =>
        {
            var before = (int)Get(window, "_drawFrameCalls")!;
            window.SetVisible(false);
            return dispatcher.InvokeAsync(() => RequireAppearance(!window.IsVisible && !window.NativeWindowIsVisible &&
                window.VisibilityHideCalls == 1 && !HasPendingVisorHide(window) &&
                (int)Get(window, "_drawFrameCalls")! == before &&
                VisibilityField(window, "_nativeWindowDispatcher") is null &&
                VisibilityField(window, "_visorHideDeadlineTimer") is null,
                "restore-only mode hides immediately without a fold frame, independent HWND thread or deadline"), DispatcherPriority.Send);
        }, DispatcherPriority.Send);
        hidden.Task.GetAwaiter().GetResult();

        var restored = dispatcher.Invoke(() =>
        {
            window.SetVisible(true);
            return dispatcher.InvokeAsync(() =>
            {
                var scene = (OverlayVisorScene)VisibilityField(window, "_visorLastScene")!;
                var renderer = (OverlayVisorRenderer)Get(window, "_visorRenderer")!;
                RequireAppearance(window.NativeWindowIsVisible && scene.RestoreFromHidden &&
                    double.IsFinite(scene.RestoreAt) && renderer.GroupMotionBusy && VisibilitySchedulerActive(window),
                    "restore-only mode draws and schedules the recovery animation");
            }, DispatcherPriority.Render);
        }, DispatcherPriority.Send);
        restored.Task.GetAwaiter().GetResult();
    }

    private static void CheckNativeVisibilityTimers()
    {
        using var window = Window(3, 960, 540);
        window.HitTraceTimerEnabledOverride = true;
        ShowVisibilityFixture(window);
        var nativeDispatcher = (Dispatcher)VisibilityField(window, "_nativeWindowDispatcher")!;
        void CheckTimers(bool running, string when) => nativeDispatcher.Invoke(() =>
        {
            RequireAppearance(VisibilityField(window, "_topmostGuardTimer") is DispatcherTimer guard && guard.IsEnabled == running &&
                VisibilityField(window, "_hitTraceTimer") is DispatcherTimer trace && trace.IsEnabled == running,
                $"both native timers have IsEnabled={running} {when}");
        }, DispatcherPriority.Send);

        CheckTimers(true, "before hide");
        window.SetVisible(false);
        RequireNativeHide(window, NativeHideReason.FoldCompleted, "native timers");
        CheckTimers(false, "while hidden");
        window.SetVisible(true);
        RequireAppearance(SpinWait.SpinUntil(() => window.NativeWindowIsVisible, 1000), "timer fixture HWND restored");
        CheckTimers(true, "after restore");
    }

    private static Dispatcher ShowVisibilityFixture(OverlayCompositionHudWindow window,
        OverlayVisorAppearance? look = OverlayVisorAppearance.Alternate, bool motion = true)
    {
        window.VisorAppearanceOverride = look;
        window.VisorModuleMotionOverride = motion;
        if (look is not null) window.VisorFoldBeforeHideOverride ??= true;
        window.Show();
        var dispatcher = (Dispatcher)Get(window, "_renderDispatcher")!;
        if (look is not null)
        {
            // only a look with fold/restore motion keeps its last scene (裁决 has none), so only such a look waits for it
            var keepsScene = OverlayVisorRenderer.SupportsVisibilityMotion(look.Value, motion);
            var ready = SpinWait.SpinUntil(() => dispatcher.Invoke(() =>
                window.FirstFrameCommitted && window.NativeWindowIsVisible &&
                (OverlayVisorAppearance)Get(window, "_visorAppearance")! == look &&
                (!keepsScene || VisibilityField(window, "_visorLastScene") is not null), DispatcherPriority.Background), 3000);
            RequireAppearance(ready, "the alternate HWND has presented its first visor frame" + (ready ? "" : dispatcher.Invoke(() =>
                $" (first frame {window.FirstFrameCommitted}, visible {window.NativeWindowIsVisible}, appearance {Get(window, "_visorAppearance")}, " +
                $"scene {VisibilityField(window, "_visorLastScene") is not null}, motion {motion})", DispatcherPriority.Background)));
        }
        return dispatcher;
    }

    private static void RequireNativeHide(OverlayCompositionHudWindow window, NativeHideReason reason, string scenario)
    {
        RequireAppearance(SpinWait.SpinUntil(() => window.LastNativeHide is not null && !window.NativeWindowIsVisible, 1000),
            $"{scenario}: HWND hid");
        var hide = window.LastNativeHide!;
        RequireAppearance(hide.Reason == reason, $"{scenario}: native hide reason {hide.Reason}, expected {reason}");
        RequireAppearance(hide.ElapsedMilliseconds is >= 0 and <= 500,
            $"{scenario}: HWND thread completed SwHide in {hide.ElapsedMilliseconds:F1} ms (limit 500 ms)");
    }

    private static void CheckBlockedVisibilityWindow(bool blockBeforeHide)
    {
        using var window = Window(3, 960, 540);
        var dispatcher = ShowVisibilityFixture(window);
        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        bool foldWasPending = false;
        void Block()
        {
            foldWasPending = HasPendingVisorHide(window);
            entered.Set();
            release.Wait(TimeSpan.FromSeconds(3));
        }

        try
        {
            if (blockBeforeHide)
            {
                dispatcher.BeginInvoke(Block, DispatcherPriority.Send);
                RequireAppearance(entered.Wait(1000), "the render dispatcher is occupied before the hide request");
            }
            window.SetVisible(false);
            if (!blockBeforeHide)
            {
                dispatcher.BeginInvoke(Block, DispatcherPriority.Send);
                RequireAppearance(entered.Wait(1000) && foldWasPending, "render work is blocked after the hide request starts a fold");
            }
            // The original immediate hide was a Send operation on this dispatcher.
            // Before the request it would wait for release. After the request it
            // would have already run. In both cases require the HWND to hide by
            // the cutoff while the dispatcher still cannot process more work.
            RequireNativeHide(window, NativeHideReason.Deadline, $"blocked render (before hide={blockBeforeHide})");
        }
        finally
        {
            release.Set();
            dispatcher.Invoke(() => { }, DispatcherPriority.Background);
        }
    }

    private static void CheckHiddenFirstEvent(bool deadlineFirst)
    {
        const string title = "Hidden event";
        using var window = Window(3, 960, 540, tweak: s => s with
        {
            ShowEventNotifications = true,
            EventNotificationTypes = OverlayEventNotificationTypes.DeathAndRespawn,
            EventNotificationPinImportant = true,
            ShowMembers = false, ShowChat = false, ShowNotice = false,
        });
        // Construction enqueues a system “event receiver connected” row. The
        // test's owner dispatcher does not pump its expiry timer while we wait.
        Call(Get(window, "_viewModel")!, "ClearEventNotifications");
        var dispatcher = ShowVisibilityFixture(window);
        dispatcher.Invoke(() => RequireAppearance(
            VisibilityField(window, "_visorLastScene") is OverlayVisorScene { Events.Count: 0 },
            "the visible event fixture has an empty live scene"), DispatcherPriority.Background);
        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        int? drawsAtDeadline = null;
        try
        {
            if (deadlineFirst)
            {
                dispatcher.BeginInvoke(() =>
                {
                    entered.Set();
                    release.Wait(TimeSpan.FromSeconds(3));
                }, DispatcherPriority.Send);
                RequireAppearance(entered.Wait(1000), "the event fixture renderer is occupied before the hide request");
            }
            window.SetVisible(false);
            RequireNativeHide(window, deadlineFirst ? NativeHideReason.Deadline : NativeHideReason.FoldCompleted, "hidden first event");
            if (deadlineFirst) drawsAtDeadline = (int)Get(window, "_drawFrameCalls")!;
        }
        finally
        {
            release.Set();
            dispatcher.Invoke(() => { }, DispatcherPriority.Background);
        }
        RequireAppearance(SpinWait.SpinUntil(() => dispatcher.Invoke(() =>
            (int)VisibilityField(window, "_completedVisorHideVersion")! != 0, DispatcherPriority.Background), 1000),
            "render-side hide completion ran for the current request");
        var draws = dispatcher.Invoke(() =>
        {
            var currentDraws = (int)Get(window, "_drawFrameCalls")!;
            RequireAppearance((bool)Get(window, "VisorTemporarilyHidden")! && !HasPendingVisorHide(window) &&
                !VisibilitySchedulerActive(window) &&
                VisibilityField(window, "_visorRefreshTimer") is not DispatcherTimer { IsEnabled: true } &&
                (drawsAtDeadline is null || drawsAtDeadline == currentDraws),
                "native hide finalizes on the render dispatcher and stops frame and refresh scheduling");
            return currentDraws;
        }, DispatcherPriority.Background);
        window.QueueGameEventNotification(OverlayEventNotificationTypes.DeathAndRespawn, title, "Fixture",
            important: true, positive: false, isCurrent: null, isDeviceLocal: true);
        // Keep the event queued while hidden long enough to detect an entry
        // timestamp that incorrectly includes the hidden interval.
        Thread.Sleep(700);
        dispatcher.Invoke(() =>
        {
            var renderer = Get(window, "_visorRenderer")!;
            RequireAppearance((int)Get(window, "_drawFrameCalls")! == draws && !VisibilitySchedulerActive(window) &&
                !(bool)Get(renderer, "_motionBusy")!,
                "a first event queued behind the hidden HWND does not draw or start the appearance timeline");
        }, DispatcherPriority.Background);
        window.SetVisible(true);
        RequireAppearance(SpinWait.SpinUntil(() => dispatcher.Invoke(() =>
            window.NativeWindowIsVisible && VisibilityField(window, "_visorLastScene") is OverlayVisorScene scene &&
            scene.ShowEvents && scene.Events.Any(row => row.Title == title), DispatcherPriority.Background), 1000),
            "the first hidden event is present in a rendered live scene after restore");
        dispatcher.Invoke(() =>
        {
            var renderer = Get(window, "_visorRenderer")!;
            var (_, entryAt, firstTitle, _, _) = ((double, double, string, string, string))Get(renderer, "_nightFirstEvent")!;
            var restoreAt = (double)VisibilityField(window, "_visorRestoreAt")!;
            RequireAppearance(firstTitle == title && double.IsFinite(restoreAt) && entryAt - restoreAt is >= 0.22 and < 0.4,
                $"the first event follows the restore frame: title={firstTitle}, EntryAt={entryAt:F6}, RestoreAt={restoreAt:F6}");
        }, DispatcherPriority.Background);
        RequireAppearance(SpinWait.SpinUntil(() => dispatcher.Invoke(() => !VisibilitySchedulerActive(window) &&
            !(bool)Get(Get(window, "_visorRenderer")!, "_motionBusy")!, DispatcherPriority.Background), 1500),
            "the restored event and frame scheduler settle");
        var settledDraws = dispatcher.Invoke(() => (int)Get(window, "_drawFrameCalls")!);
        Thread.Sleep(180);
        RequireAppearance(dispatcher.Invoke(() => (int)Get(window, "_drawFrameCalls")!) == settledDraws,
            "the settled restored event draws zero additional frames");
    }

    private static void CheckVisibilityRallyHandoff()
    {
        var rally = new OverlayRallySlot(Guid.NewGuid(), "Fixture rally", "Window handoff", "", "Active",
            DateTimeOffset.UtcNow.AddMinutes(10), Chinese: false, Traditional: false);
        using var hud = Window(3, 960, 540);
        using var banner = Window(1, 960, 540, tweak: s => s with
        {
            ShowNotice = false, ShowSquads = false, ShowMission = false, ShowMembers = false, ShowChat = false,
        });
        var hudDispatcher = ShowVisibilityFixture(hud);
        var bannerDispatcher = ShowVisibilityFixture(banner, look: null);
        RequireAppearance(hud.ShowRally(rally), "rally handoff: the outgoing HUD render dispatcher accepts the rally");
        RequireAppearance(banner.ShowRally(rally), "rally handoff: the incoming banner render dispatcher accepts the rally");
        var hudRallyFrame = hud.LastPublishedFrameDrawn;
        var bannerRallyFrame = banner.LastPublishedFrameDrawn;
        RequireAppearance(hudRallyFrame.Wait(TimeSpan.FromSeconds(5)) && hudRallyFrame.Result,
            "rally handoff: the outgoing HUD draws the rally before handoff");
        RequireAppearance(bannerRallyFrame.Wait(TimeSpan.FromSeconds(5)) && bannerRallyFrame.Result,
            "rally handoff: the incoming banner draws the rally before hiding");
        banner.SetVisible(false);
        bannerDispatcher.Invoke(() => { }, DispatcherPriority.Send);
        RequireAppearance(!banner.NativeWindowIsVisible, "the standalone rally HWND is initially hidden");

        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        hudDispatcher.BeginInvoke(() =>
        {
            entered.Set();
            release.Wait(TimeSpan.FromSeconds(3));
        }, DispatcherPriority.Send);
        try
        {
            RequireAppearance(entered.Wait(1000), "the outgoing rally HWND render dispatcher is blocked");
            var watch = Stopwatch.StartNew();
            hud.SetVisible(false);
            banner.SetVisible(true);
            double incoming = double.PositiveInfinity;
            SpinWait.SpinUntil(() =>
            {
                if (double.IsInfinity(incoming) && banner.NativeWindowIsVisible) incoming = watch.Elapsed.TotalMilliseconds;
                return double.IsFinite(incoming);
            }, 550);
            RequireNativeHide(hud, NativeHideReason.Deadline, "rally handoff outgoing HWND");
            RequireAppearance(incoming <= 500, $"rally handoff incoming HWND observed at {incoming:F1} ms");
        }
        finally
        {
            release.Set();
            hudDispatcher.Invoke(() => { }, DispatcherPriority.Background);
        }
    }

    private static void CheckRetainedSceneAnnouncement()
    {
        using var window = Window(3, 960, 540);
        var dispatcher = ShowVisibilityFixture(window);
        window.SetVisible(false);
        var receipt = ("visibility-fixture-" + Guid.NewGuid().ToString("N"), "fixture-receipt");
        dispatcher.Invoke(() =>
        {
            var held = (OverlayVisorScene)VisibilityField(window, "_visorLastScene")!;
            RequireAppearance(HasPendingVisorHide(window) && held.NoticeBody != "New fixture notice",
                "the fold retains the previous scene");
            var state = Get(window, "_state")!;
            var next = state.GetType().GetMethod("<Clone>$")!.Invoke(state, null)!;
            next.GetType().GetProperty("ShowNotice")!.SetValue(next, true);
            next.GetType().GetProperty("FleetNoticeTitle")!.SetValue(next, "Fixture announcement");
            next.GetType().GetProperty("FleetNotice")!.SetValue(next, "New fixture notice");
            window.GetType().GetField("_state", All)!.SetValue(window, next);
            window.GetType().GetField("_announcementOnScreen", All)!.SetValue(window, receipt);
            Call(window, "DrawFrame");
            RequireAppearance(Equals(VisibilityField(window, "_announcementOnScreen"), receipt),
                "a committed fold frame leaves the new announcement awaiting the screen");
        }, DispatcherPriority.Send);
        window.SetVisible(true);
        RequireAppearance(SpinWait.SpinUntil(() => dispatcher.Invoke(() => window.NativeWindowIsVisible &&
            VisibilityField(window, "_announcementOnScreen") is null &&
            VisibilityField(window, "_visorLastScene") is OverlayVisorScene { NoticeBody: "New fixture notice" },
            DispatcherPriority.Background), 1500), "visible frames acknowledge the announcement from the live scene");
    }

    internal static void NightshadeHidePictures(string output, string? backdrop)
    {
        using var surface = new AppearanceSurface();
        var full = VisibilityFixture(AlternateAppearance(AppearanceFixture()));
        if (!OverlayVisorRenderer.SupportsVisibilityMotion(full.Style.Appearance, full.ModuleMotion)) return;
        Directory.CreateDirectory(output);

        void Clip(string name, OverlayVisorScene initial, Func<double, OverlayVisorScene> at, int frames)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.Draw(renderer, initial, 1);
            surface.Draw(renderer, initial, 3);
            for (var n = 0; n < frames; n++)
            {
                var now = 5 + n / 60.0;
                surface.Draw(renderer, at(now), now);
                Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"{name}-{n:000}.png"));
            }
        }

        foreach (var id in new[] { "team", "events", "chat" })
            Clip($"{id}-show", VisibilityModule(full, id, false), _ => VisibilityModule(full, id, true), 45);
        Clip("hide", full, _ => full with { HideAt = 5 }, 31);
        var hidden = full with { HideAt = 2 };
        Clip("restore", hidden, _ => hidden with { RestoreAt = 5 }, 31);
        Clip("reverse", full, now => full with { HideAt = 5, RestoreAt = now >= 5.1 ? 5.1 : double.NegativeInfinity }, 36);
    }
}
