using System.Collections.Immutable;
using System.Reflection;
using System.Windows.Threading;
using StarBridge.OverlayRuntime.Windows.Music;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// 0.7.4 夜幕之声 N3: the scene and renderer hooks it draws through. Nothing here draws 夜幕之声 itself (N4/N5): the
/// checks hold the other looks to their pixels with music in the scene, keep the music source to the one look that draws
/// it, and pace music frames at the overlay's own 30 fps cap.
/// </summary>
internal static partial class OverlayVisorTests
{
    internal static void RunNightfallHooks()
    {
        RunVisorCheck("music pacing", CheckMusicPacing);
        RunVisorCheck("game sound levels use 33 ms slots", CheckGameLevelHistory);
        RunVisorCheck("music wanted only for 夜幕之声 shown", CheckMusicWanted);
        RunVisorCheck("chat arrival times", CheckChatArrivals);
        RunVisorCheck("layer padding", CheckLayerPad);
        RunVisorCheck("music source copy", CheckMusicSourceCopy);
        RunVisorCheck("music options rebuild only on change", CheckMusicOptions);
        RunVisorCheck("Nightfall options reach only Alternate3", CheckNightfallStyleOptions);
        RunVisorCheck("offscreen", () =>
        {
            using var surface = new AppearanceSurface();
            RunVisorCheck("music leaves other looks' pixels alone", () => CheckMusicKeepsPixels(surface));
#if STARBRIDGE_COMMERCIAL_APPEARANCES
            CheckNightfallTitleCrawl(surface);
#endif
#if !STARBRIDGE_COMMERCIAL_APPEARANCES
            RunVisorCheck("夜幕之声 without its drawing is the default visor", () => CheckNightfallFallsBack(surface));
#endif
        });
        RunVisorCheck("window music lifecycle", CheckWindowMusicLifecycle);
        RunVisorCheck("committed music frames and pause", CheckWindowMusicFrames);
        RunVisorCheck("runtime dispose waits for music", CheckRuntimeMusicDisposal);
        RunVisorCheck("hidden window cancels queued music starts", CheckQueuedMusicCancellation);
        RunVisorCheck("hide cancels audio before TryStart", () => CheckBlockedAudioStart(window => window.SetVisible(false)));
        RunVisorCheck("appearance override cancels audio before TryStart",
            () => CheckBlockedAudioStart(window => window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate2));
        RunVisorCheck("Close cancels audio before TryStart", () => CheckBlockedAudioStart(window => window.Close()));
        RunVisorCheck("window Dispose cancels audio before TryStart", () => CheckBlockedAudioStart(window => window.Dispose()));
        RunVisorCheck("runtime Dispose on a detached render dispatcher cancels audio without waiting", CheckRenderThreadRuntimeDisposal);
        RunVisorCheck("a stopped session's queued callback cannot draw a new session", CheckStaleMusicCallback);
        RunVisorCheck("cancellation during TryStart stops successful capture", CheckCancellationDuringAudioStart);
    }

    private static OverlayVisorMusic Playing(long version, bool paused = false, string title = "远航序曲") => new()
    {
        Version = version, HasMedia = true, IsPaused = paused, Title = title, Artist = "星港乐队",
        Bands = [.. Enumerable.Range(0, 24).Select(i => i / 24f)], LeftLevel = 0.6f, RightLevel = 0.5f,
    };

#if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static void CheckNightfallTitleCrawl(AppearanceSurface surface)
    {
        const string longTitle = "Lights Over the Outer Stations Extended Mix";
        var scene = NightfallFixture();
        // Hold the beat inputs still: only AnimationTime advances, isolating the title's crawl.
        var track = NightfallTrack() with { Title = longTitle };
        using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
        var chrome = OverlayVisorDraw.DescribeModule(scene, "team", AppearanceTime);
        RequireAppearance(chrome is not null, "nightfall members expose their chrome for crawl keys");
        string Key(OverlayVisorMusic music, double seconds)
        {
            var draw = new OverlayVisorDraw(painter, OverlayVisorDraw.ModuleStyle(scene.Style, chrome), false, seconds)
            {
                Chrome = chrome, Music = music with { AnimationTime = TimeSpan.FromSeconds(seconds) },
            };
            var key = draw.MusicStaticKey("team", out var moving);
            RequireAppearance(key is not null && moving, "nightfall members split static and moving music parts");
            return key!;
        }

        RunVisorCheck("a long title's static key follows its crawl", () =>
        {
            var first = Key(track, 10.0);
            var next = Key(track, 10.1);
            RequireAppearance(first.Contains("|s", StringComparison.Ordinal) && first != next,
                "a playing long title changes its crawl key between 10.0 and 10.1 s");
        });
        RunVisorCheck("a short title keeps one static key", () =>
        {
            var shortTrack = track with { Title = "夜" };
            var first = Key(shortTrack, 10.0);
            RequireAppearance(!first.Contains("|s", StringComparison.Ordinal) && first == Key(shortTrack, 10.1),
                "a fitting title keeps its old key as animation time advances");
        });
        RunVisorCheck("a paused long title adds no crawl", () =>
        {
            var paused = track with { IsPaused = true };
            RequireAppearance(!paused.Playing && !Key(paused, 10.0).Contains("|s", StringComparison.Ordinal) &&
                              !Key(paused, 10.1).Contains("|s", StringComparison.Ordinal),
                "a paused long title has no crawl part in its static key");
        });

        int Redraws(string title)
        {
            using var renderer = NightfallRenderer(surface);
            // Prime at 10.000 s, then measure 15 new snapshots at 30 fps through 10.500 s.
            surface.Draw(renderer, scene with { Music = track with { Title = title, Version = 100,
                AnimationTime = TimeSpan.FromSeconds(10) } }, 10);
            var before = renderer.Redraws;
            for (var frame = 1; frame <= 15; frame++)
            {
                var seconds = 10 + frame / 30.0;
                surface.Draw(renderer, scene with { Music = track with { Title = title, Version = 100 + frame,
                    AnimationTime = TimeSpan.FromSeconds(seconds) } }, seconds);
            }
            return renderer.Redraws - before;
        }
        RunVisorCheck("a long title redraws its static layer while crawling", () =>
        {
            var redraws = Redraws(longTitle);
            RequireAppearance(redraws >= 10, $"long title: {redraws} full static redraws over 15 frames (expected >= 10)");
        });
        RunVisorCheck("a short title reuses its static layer", () =>
        {
            var redraws = Redraws("夜");
            RequireAppearance(redraws <= 3, $"short title: {redraws} full static redraws over 15 frames (expected <= 3)");
        });
    }
#endif

    private static void CheckMusicPacing()
    {
        var pacer = new OverlayVisorMusicPacer();
        RequireAppearance(pacer.Next(null, 0) is null, "no reading asks for no frame");
        RequireAppearance(pacer.Next(Playing(1), 0) == TimeSpan.Zero, "a first playing reading is drawn at once");
        pacer.Drawn(Playing(1), 10);
        RequireAppearance(pacer.Next(Playing(1), 10.5) is null, "the reading already drawn asks for nothing");
        var soon = pacer.Next(Playing(2), 10.01);
        RequireAppearance(soon is { } wait && Math.Abs(wait.TotalSeconds - (1.0 / 30 - 0.01)) <= 1e-6,
            $"a new reading within 1/30 s waits for the rest of it ({soon})");
        RequireAppearance(pacer.Next(Playing(2), 10 + 1.0 / 30 + 0.001) == TimeSpan.Zero, "after 1/30 s it is drawn at once");
        pacer.Drawn(Playing(3, paused: true), 11);
        RequireAppearance(pacer.Next(Playing(4, paused: true), 12) is null, "paused and drawn paused: no frames");
        var seek = Playing(8, paused: true) with { Position = TimeSpan.FromSeconds(45) };
        RequireAppearance(pacer.Next(seek, 12) == TimeSpan.Zero, "seeking while paused requests one frame");
        pacer.Drawn(null, 11);
        RequireAppearance(pacer.Next(new OverlayVisorMusic { Version = 9 }, 12) is null,
            "the first no-media snapshot repeats the frame already drawn");
        pacer.Drawn(Playing(3, paused: true), 11);
        RequireAppearance(pacer.Next(Playing(5, paused: true, title: "夜航频率"), 12) == TimeSpan.Zero,
            "a new song while paused is drawn once");
        pacer.Drawn(Playing(6), 13);
        RequireAppearance(pacer.Next(Playing(7, paused: true), 14) == TimeSpan.Zero, "pausing draws the still look once");
        var noMedia = new OverlayVisorMusic { Version = 8 };
        RequireAppearance(pacer.Next(noMedia, 14) == TimeSpan.Zero, "losing media draws the still look once");
        pacer.Drawn(noMedia, 14);
        RequireAppearance(pacer.Next(noMedia with { Version = 9 }, 15) is null, "idle readings after losing media stay idle");
        pacer.Reset();
        RequireAppearance(pacer.Next(Playing(7, paused: true), 15) == TimeSpan.Zero, "after a stop the next reading is drawn");
        RequireAppearance(OverlayVisorMusicPacer.FrameCap == 30, "music frames are capped at 30 a second");
    }

    private static void CheckGameLevelHistory()
    {
        var history = new OverlayVisorMusicSource.LevelHistory();
        float[] Add(int ms, float level) => history.Push(TimeSpan.FromMilliseconds(ms), level).ToArray();
        RequireAppearance(Add(0, 0.25f).SequenceEqual(new[] { 0.25f }), "first level initializes history");
        RequireAppearance(Add(9, 0.5f).SequenceEqual(new[] { 0.5f }), "a faster sample replaces the same slot");
        RequireAppearance(Add(99, 0.75f).SequenceEqual(new[] { 0.5f, 0.5f, 0.5f, 0.75f }),
            "a delayed sample advances by elapsed slots and holds the previous reading");
        RequireAppearance(Add(10000, 1).Length == 90, "a delay cannot grow the rolling history past capacity");
        history.Clear();
        RequireAppearance(Add(10033, 0.1f).SequenceEqual(new[] { 0.1f }), "a new session starts with one slot");
    }

    private static void CheckMusicWanted()
    {
        RequireAppearance(OverlayCompositionHudWindow.VisorMusicWanted(OverlayVisorAppearance.Alternate3, true, false, false, false),
            "夜幕之声 shown wants music");
        foreach (var look in new[] { OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2 })
            RequireAppearance(!OverlayCompositionHudWindow.VisorMusicWanted(look, true, false, false, false), $"{look} never wants music");
        RequireAppearance(!OverlayCompositionHudWindow.VisorMusicWanted(OverlayVisorAppearance.Alternate3, false, false, false, false), "hidden: no music");
        RequireAppearance(!OverlayCompositionHudWindow.VisorMusicWanted(OverlayVisorAppearance.Alternate3, true, true, false, false), "hiding: no music");
        RequireAppearance(!OverlayCompositionHudWindow.VisorMusicWanted(OverlayVisorAppearance.Alternate3, true, false, true, false), "closing: no music");
        RequireAppearance(!OverlayCompositionHudWindow.VisorMusicWanted(OverlayVisorAppearance.Alternate3, true, false, false, true), "temporarily hidden: no music");
    }

    private static void CheckChatArrivals()
    {
        var seen = new Dictionary<object, double>();
        var first = OverlayCompositionHudWindow.ChatArrivals(seen, ["a", "b"], baseline: true, 5);
        RequireAppearance(first.All(double.IsNegativeInfinity), "lines there when the visor opens have no arrival to play");
        var next = OverlayCompositionHudWindow.ChatArrivals(seen, ["a", "b", "c"], baseline: false, 7);
        RequireAppearance(double.IsNegativeInfinity(next[0]) && next[2] == 7, "a new line arrives when first seen");
        var later = OverlayCompositionHudWindow.ChatArrivals(seen, ["b", "c"], baseline: false, 9);
        RequireAppearance(later[1] == 7 && !seen.ContainsKey("a"), "a line keeps its arrival; gone lines are forgotten");
    }

    private static void CheckLayerPad()
    {
        foreach (var look in new[] { OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2 })
            RequireAppearance(OverlayVisorRenderer.LayerPad(look) == OverlayVisorRenderer.Pad, $"{look} keeps the {OverlayVisorRenderer.Pad} padding");
        RequireAppearance(OverlayVisorRenderer.LayerPad(OverlayVisorAppearance.Alternate3) >= OverlayVisorRenderer.Pad,
            "夜幕之声 never pads less than the default");
    }

    private static void CheckMusicSourceCopy()
    {
        var reading = new OverlayMusicSnapshot
        {
            HasMedia = true, IsPaused = false, Title = "引力回声", Artist = "北冕",
            Cover = new OverlayMusicCover(9, ImmutableArray.Create<byte>(1, 2, 3, 4)),
            Position = TimeSpan.FromSeconds(84), Duration = TimeSpan.FromSeconds(198),
            LeftLevel = 0.4f, RightLevel = 0.3f, BeatCount = 12, IsFallback = true,
            RecentBeats = [new OverlayMusicBeat(0.25, 0.8f)],
        };
        var copy = OverlayVisorMusicSource.Convert(reading, 3);
        RequireAppearance(copy.Version == 3 && copy.Playing && copy.Title == "引力回声" && copy.Artist == "北冕" &&
            copy.CoverRevision == 9 && copy.Cover.Length == 4 && copy.Duration == TimeSpan.FromSeconds(198) &&
            copy.Bands.Length == 24 && copy.Waveform.Length == 96 && copy.BeatCount == 12 && copy.IsFallback &&
            copy.RecentBeats is [(0.25, 0.8f)] && copy.AnalysisFormat == (OverlayBeatDetector.SampleRate, 2, 32),
            "the visor's copy carries the reading and analyzer format");
        var game = OverlayVisorMusicSource.Convert(new OverlayMusicSnapshot
        {
            AudioSource = OverlayMusicAudioSource.Game, LeftLevel = 0.4f,
        }, 4);
        RequireAppearance(game is { IsGameAudio: true, HasMedia: false, Playing: true },
            "a game audio signal can drive snapshots without a media session");
        var media = new TestMedia();
        using var published = new ManualResetEventSlim();
        var source = new OverlayVisorMusicSource(() => new OverlayMusicService(media, new NoSound(), fallbackSource: new NoSound()));
        source.Changed += (_, _) =>
        {
            if (source.Current is { Title: "Fixture" }) published.Set();
        };
        RequireAppearance(source.Current is null, "a source not started has no reading");
        try
        {
            source.Start();
            source.Start();
            RequireAppearance(published.Wait(3000), "the capture callback publishes the converted reading");
            var a = source.Current;
            RequireAppearance(a is { Title: "Fixture" } && ReferenceEquals(a, source.Current), "one reading is converted once");
        }
        finally
        {
            source.Stop();
            source.Stop();
            RequireAppearance(source.DisposeAsync().AsTask().Wait(TimeSpan.FromSeconds(5)), "the stopped service is drained");
        }
        RequireAppearance(source.Current is null, "a stopped source has no reading");
    }

    private static void CheckMusicOptions()
    {
        var created = new System.Collections.Concurrent.ConcurrentQueue<NightfallMusicOptions>();
        using var published = new AutoResetEvent(false);
        var source = new OverlayVisorMusicSource(options =>
        {
            created.Enqueue(options);
            return new OverlayMusicService(new TestMedia(), new NoSound(), fallbackSource: new NoSound());
        });
        source.Changed += (_, _) =>
        {
            if (source.Current is { Title: "Fixture" }) published.Set();
        };
        var initial = NightfallVisorOptions.Default.Music;
        var changed = new NightfallMusicOptions(NightfallAudioSource.Game,
            NightfallBeatSource.Snare, NightfallBeatSensitivity.High);
        try
        {
            source.Configure(initial);
            RequireAppearance(created.IsEmpty, "configuration does not start a hidden source");
            source.Start();
            RequireAppearance(published.WaitOne(3000), "initial service publishes");
            source.Configure(initial);
            RequireAppearance(source.Current is not null && created.SequenceEqual([initial]), "same parameters keep the session");
            source.Configure(changed);
            RequireAppearance(SpinWait.SpinUntil(() => created.Count == 2, 3000), "new parameters rebuild the service");
            source.Configure(changed);
        }
        finally
        {
            RequireAppearance(source.DisposeAsync().AsTask().Wait(TimeSpan.FromSeconds(5)), "the replacement service is drained");
        }
        RequireAppearance(created.SequenceEqual([initial, changed]), "each distinct configuration reaches the factory once");
    }

    private static void CheckNightfallStyleOptions()
    {
        var style = AppearanceFixture().Style;
        var options = NightfallVisorOptions.Default with { Hologram = NightfallHologram.Below };
        foreach (var appearance in Enum.GetValues<OverlayVisorAppearance>())
        {
            var projected = style.ForAppearance(appearance, options);
            RequireAppearance(projected.NightfallOptions ==
                (appearance == OverlayVisorAppearance.Alternate3 ? options : null),
                $"{appearance}: only Nightfall receives options");
        }
    }

    private static void CheckMusicKeepsPixels(AppearanceSurface surface)
    {
        var fixture = AppearanceFixture();
        foreach (var look in new[] { OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2 })
        {
            var scene = fixture with { Style = fixture.Style with { Appearance = look } };
            var plain = SettledPixels(surface, scene);
            var withMusic = SettledPixels(surface, scene with { Music = Playing(42) });
            RequireAppearance(plain.AsSpan().SequenceEqual(withMusic), $"{look}: a music reading in the scene changes no pixel");
            if (look == OverlayVisorAppearance.Default) continue;

            using var renderer = ParityRenderer(surface);
            scene = scene with
            {
                ShowChat = true, ShowTeam = false, ShowNotice = false, ModuleMotion = false, Music = Playing(42),
            };
            surface.DrawSettled(renderer, scene);
            var counts = (renderer.Redraws, renderer.ChatRedraws);
            RequireAppearance(counts.ChatRedraws > 0 && scene.Chat.Count > 0, $"{look}: the fixture draws chat");
            surface.Draw(renderer, scene, 20);
            RequireAppearance(counts == (renderer.Redraws, renderer.ChatRedraws), $"{look}: unchanged chat stays cached");
            surface.Draw(renderer, scene with { Music = Playing(43) }, 20);
            RequireAppearance(counts == (renderer.Redraws, renderer.ChatRedraws), $"{look}: music version changes no layer redraw count");
            surface.Draw(renderer, scene with { Music = Playing(43), Chat = scene.Chat.Select(row => row with { ArrivedAt = 19 }).ToArray() }, 20);
            RequireAppearance(counts == (renderer.Redraws, renderer.ChatRedraws), $"{look}: chat arrival changes no layer redraw count");
        }
    }

    private static void CheckNightfallFallsBack(AppearanceSurface surface)
    {
        var fixture = AppearanceFixture();
        var nightfall = fixture with { Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate3 }, Music = Playing(7) };
        if (OverlayVisorDraw.DescribeModule(nightfall, "team", AppearanceTime) is not null)
        {
            Console.WriteLine("SKIP 夜幕之声 has its own drawing in this build");
            return;
        }
        var plain = SettledPixels(surface, fixture with { Style = fixture.Style with { Appearance = OverlayVisorAppearance.Default } });
        RequireAppearance(plain.AsSpan().SequenceEqual(SettledPixels(surface, nightfall)),
            "夜幕之声 with no drawing of its own draws the default visor, music or not");
    }

    private static byte[] SettledPixels(AppearanceSurface surface, OverlayVisorScene scene)
    {
        using var renderer = ParityRenderer(surface);
        surface.DrawSettled(renderer, scene);
        return Pixels(surface.Context, surface.Bitmap);
    }

    private static void CheckWindowMusicLifecycle()
    {
        var source = new CountingMusicSource();
        using var window = Window(3, 960, 540);
        window.VisorMusicSource = source;
        window.VisorFoldBeforeHideOverride = false;
        var dispatcher = ShowVisibilityFixture(window, OverlayVisorAppearance.Default, motion: false);
        RequireAppearance(source.Starts == 0, "the default visor never starts the music source");
        window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate3;
        Redraw(window, dispatcher);
        RequireAppearance(SpinWait.SpinUntil(() => source.Running, 3000) && source.Starts == 1, "夜幕之声 shown starts the source once");
        var frame = CommittedFrame(window, dispatcher).Count;
        source.Publish(Playing(1));
        RequireFrame(window, dispatcher, frame + 1);
        window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate2;
        Redraw(window, dispatcher);
        RequireAppearance(SpinWait.SpinUntil(() => !source.Running, 3000) && source.Stops == 1, "switching to another look stops the source once");
        window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate3;
        Redraw(window, dispatcher);
        RequireAppearance(SpinWait.SpinUntil(() => source.Running, 3000) && source.Starts == 2, "switching back starts a fresh session");
        window.SetVisible(false);
        RequireAppearance(SpinWait.SpinUntil(() => !source.Running, 3000) && source.Stops == 2, "hiding the overlay stops the source once");
        frame = CommittedFrame(window, dispatcher).Count;
        source.Publish(Playing(2));
        RequireAppearance(CommittedFrame(window, dispatcher).Count == frame, "a reading after hide submits no frame");

        foreach (var close in new[] { true, false })
        {
            var closingSource = new CountingMusicSource();
            using var closingWindow = Window(3, 960, 540);
            closingWindow.VisorMusicSource = closingSource;
            var render = ShowVisibilityFixture(closingWindow, OverlayVisorAppearance.Alternate3, motion: false);
            RequireAppearance(closingSource is { Starts: 1, Running: true }, "the closing fixture started capture");
            var before = CommittedFrame(closingWindow, render).Count;
            closingSource.Publish(Playing(1));
            RequireFrame(closingWindow, render, before + 1);
            if (close) closingWindow.Close();
            else closingWindow.Dispose();
            RequireAppearance(SpinWait.SpinUntil(() => !closingSource.Running, 3000) && closingSource.Stops == 1,
                close ? "Close stops capture once" : "window Dispose stops capture once");
        }
    }

    private static void CheckWindowMusicFrames()
    {
        var source = new CountingMusicSource();
        using var window = Window(3, 960, 540);
        window.VisorMusicSource = source;
        var dispatcher = ShowVisibilityFixture(window, OverlayVisorAppearance.Alternate3, motion: false);
        var count = CommittedFrame(window, dispatcher).Count;
        source.Publish(new OverlayVisorMusic { Version = 100 });
        Thread.Sleep(100);
        RequireAppearance(CommittedFrame(window, dispatcher).Count == count,
            "the first no-media snapshot after a no-media draw submits no frame");
        DateTimeOffset? lastFrame = null;
        for (var version = 1; version <= 6; version++)
        {
            source.Publish(Playing(version));
            var frame = RequireFrame(window, dispatcher, ++count);
            if (lastFrame is { } previous)
            {
                var seconds = (frame - previous).TotalSeconds;
                RequireAppearance(seconds >= 1.0 / 30 - 0.002, $"committed music frames are at least 31.3 ms apart: {seconds * 1000:F2} ms");
            }
            lastFrame = frame;
        }

        source.Publish(Playing(7, paused: true));
        RequireFrame(window, dispatcher, ++count);
        for (var version = 8; version <= 12; version++)
        {
            source.Publish(Playing(version, paused: true));
            RequireAppearance(CommittedFrame(window, dispatcher).Count == count, "another paused reading submits no frame");
        }
        Thread.Sleep(120);
        RequireAppearance(CommittedFrame(window, dispatcher).Count == count, "the pause submitted just one frame");
        var seek = Playing(101, paused: true) with { Position = TimeSpan.FromSeconds(45) };
        source.Publish(seek);
        RequireFrame(window, dispatcher, ++count);
        source.Publish(seek with { Version = 102 });
        Thread.Sleep(100);
        RequireAppearance(CommittedFrame(window, dispatcher).Count == count,
            "the same paused position submits no second seek frame");

        source.Publish(Playing(13));
        RequireFrame(window, dispatcher, ++count);
        var delayedTick = 0;
        dispatcher.Invoke(() =>
        {
            var now = (double)typeof(OverlayCompositionHudWindow).GetProperty("VisorNow", BindingFlags.Static | BindingFlags.NonPublic)!.GetValue(null)!;
            ((OverlayVisorMusicPacer)Get(window, "_visorMusicPacer")!).Drawn(Playing(13), now);
            source.Publish(Playing(14), notify: false);
            Call(window, "RequestVisorMusicFrame");
            var timer = (DispatcherTimer)Get(window, "_visorMusicTimer")!;
            RequireAppearance(timer.IsEnabled && (int)Get(window, "_committedFrameCount")! == count, "a playing frame is actually queued");
            timer.Tick += (_, _) => Interlocked.Increment(ref delayedTick);
            // A regular redraw can settle the pause before the pending music callback runs.
            source.Publish(Playing(15, paused: true), notify: false);
            Call(window, "DrawFrame");
            RequireAppearance(timer.IsEnabled, "the old timer is still queued after the pause frame");
        }, DispatcherPriority.Send);
        RequireFrame(window, dispatcher, ++count);
        RequireAppearance(SpinWait.SpinUntil(() => Volatile.Read(ref delayedTick) > 0, 3000), "the pending timer fired after the pause frame");
        RequireAppearance(CommittedFrame(window, dispatcher).Count == count, "the pending timer submitted no frame after the pause frame");
    }

    private static (int Count, DateTimeOffset At) CommittedFrame(OverlayCompositionHudWindow window, Dispatcher dispatcher) =>
        dispatcher.Invoke(() => ((int)Get(window, "_committedFrameCount")!, (DateTimeOffset)Get(window, "_frameNowUtc")!),
            DispatcherPriority.Background);

    private static DateTimeOffset RequireFrame(OverlayCompositionHudWindow window, Dispatcher dispatcher, int expected)
    {
        RequireAppearance(SpinWait.SpinUntil(() => CommittedFrame(window, dispatcher).Count >= expected, 3000),
            $"frame {expected} was committed");
        var frame = CommittedFrame(window, dispatcher);
        RequireAppearance(frame.Count == expected, $"expected exactly {expected} committed frames, got {frame.Count}");
        return frame.At;
    }

    private static void CheckRuntimeMusicDisposal()
    {
        var source = new CountingMusicSource();
        using var runtime = new NativeInformationOverlayRuntime { VisorMusicSourceFactory = () => source };
        RequireAppearance(ReferenceEquals(Get(runtime, "VisorMusicSource"), source), "the runtime owns the fixture source");
        source.Start();
        var disposing = Task.Run(runtime.Dispose);
        try
        {
            RequireAppearance(source.DisposalStarted.Task.Wait(3000) && !disposing.IsCompleted,
                "runtime Dispose entered source teardown and is waiting for it");
        }
        finally { source.FinishDisposal.TrySetResult(); }
        RequireAppearance(disposing.Wait(3000) && source is { Starts: 1, Stops: 1, Running: false },
            "runtime Dispose returns after capture has stopped");
    }

    private static void CheckQueuedMusicCancellation()
    {
        using var creating = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        var media = new TestMedia();
        var factories = 0;
        var changes = 0;
        var source = new OverlayVisorMusicSource(() =>
        {
            Interlocked.Increment(ref factories);
            creating.Set();
            if (!release.Wait(TimeSpan.FromSeconds(10))) throw new TimeoutException("the test did not release the factory");
            return new OverlayMusicService(media, new NoSound(), fallbackSource: new NoSound());
        });
        source.Changed += (_, _) => Interlocked.Increment(ref changes);
        try
        {
            using var window = Window(3, 960, 540);
            window.VisorMusicSource = source;
            window.VisorFoldBeforeHideOverride = false;
            var dispatcher = ShowVisibilityFixture(window, OverlayVisorAppearance.Alternate3, motion: false);
            RequireAppearance(creating.Wait(3000), "the first start reached the factory but has not started capture");

            // Switching away/back queues another start behind the blocked first session.
            window.VisorAppearanceOverride = OverlayVisorAppearance.Default;
            Redraw(window, dispatcher);
            window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate3;
            Redraw(window, dispatcher);
            window.SetVisible(false);
            RequireAppearance(SpinWait.SpinUntil(() => dispatcher.Invoke(() => !window.IsVisible &&
                !(bool)Get(window, "_visorMusicRunning")!, DispatcherPriority.Background), 3000),
                "the window hides and invalidates its queued start while the first is still blocked");
        }
        finally
        {
            release.Set();
            RequireAppearance(source.DisposeAsync().AsTask().Wait(TimeSpan.FromSeconds(5)), "both invalidated sessions are drained");
        }
        RequireAppearance(factories == 1 && media.Reads == 0 && changes == 0 && source.Current is null,
            "the queued start never reaches the factory and neither canceled session starts capture or publishes");
    }

    private static void CheckBlockedAudioStart(Action<OverlayCompositionHudWindow> stop)
    {
        using var audio = new BlockedAudioStart();
        var source = new OverlayVisorMusicSource(() => new OverlayMusicService(new TestMedia(playing: true), audio, fallbackSource: new NoSound()));
        using var window = Window(3, 960, 540);
        window.VisorMusicSource = source;
        window.VisorFoldBeforeHideOverride = false;
        var dispatcher = ShowVisibilityFixture(window, OverlayVisorAppearance.Alternate3, motion: false);
        using var renderPaused = new ManualResetEventSlim();
        using var resumeRender = new ManualResetEventSlim();
        var renderBlock = dispatcher.BeginInvoke(DispatcherPriority.Send, new Action(() =>
        {
            renderPaused.Set();
            if (!resumeRender.Wait(10000)) throw new TimeoutException("the test did not release the render dispatcher");
        }));
        try
        {
            RequireAppearance(renderPaused.Wait(3000) && audio.Resolving.Wait(3000),
                "rendering and audio resolution are both held before TryStart");
            stop(window);
            audio.Release.Set();
            RequireAppearance(audio.Finished.Wait(3000), "the canceled service exited before rendering resumed");
            RequireAppearance(audio.Starts == 0 && !audio.IsRunning && source.Current is null,
                "TryStart never ran and the canceled session did not publish");
        }
        finally
        {
            audio.Release.Set();
            resumeRender.Set();
            RequireAppearance(source.DisposeAsync().AsTask().Wait(5000), "the fixture source drained");
            RequireAppearance(renderBlock.Task.Wait(5000), "the render fixture resumed");
        }
    }

    private static void CheckRenderThreadRuntimeDisposal()
    {
        using var audio = new BlockedAudioStart();
        var source = new OverlayVisorMusicSource(() => new OverlayMusicService(new TestMedia(playing: true), audio, fallbackSource: new NoSound()));
        using var runtime = new NativeInformationOverlayRuntime { VisorMusicSourceFactory = () => source };
        RequireAppearance(ReferenceEquals(Get(runtime, "VisorMusicSource"), source) && runtime.GetType().GetField("_window", All)!.GetValue(runtime) is null,
            "the runtime owns the source but has no registered window");
        using var window = Window(3, 960, 540);
        window.VisorMusicSource = source;
        var render = ShowVisibilityFixture(window, OverlayVisorAppearance.Alternate3, motion: false);
        try
        {
            RequireAppearance(audio.Resolving.Wait(3000), "audio resolution is held before TryStart");
            var elapsed = render.Invoke(() =>
            {
                var watch = System.Diagnostics.Stopwatch.StartNew();
                runtime.Dispose();
                return watch.Elapsed;
            }, DispatcherPriority.Send);
            RequireAppearance(elapsed < TimeSpan.FromMilliseconds(500), $"render dispatcher Dispose took {elapsed.TotalMilliseconds:F0} ms");
            audio.Release.Set();
            RequireAppearance(audio.Finished.Wait(3000), "runtime disposal canceled the worker without a render frame");
            RequireAppearance(audio.Starts == 0 && !audio.IsRunning && source.Current is null,
                "runtime disposal prevented capture and publication");
        }
        finally
        {
            audio.Release.Set();
            RequireAppearance(source.DisposeAsync().AsTask().Wait(5000), "the runtime fixture source drained");
        }
    }

    private static void CheckStaleMusicCallback()
    {
        var source = new CountingMusicSource();
        using var window = Window(3, 960, 540);
        window.VisorMusicSource = source;
        var render = ShowVisibilityFixture(window, OverlayVisorAppearance.Alternate3, motion: false);
        var count = render.Invoke(() =>
        {
            source.Publish(Playing(1)); // Queues a Render callback behind this operation.
            window.VisorAppearanceOverride = OverlayVisorAppearance.Default;
            window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate3;
            Call(window, "DrawFrame");
            RequireAppearance(source is { Starts: 2, Running: true }, "the replacement session is running before the old callback");
            source.Publish(Playing(2), notify: false);
            return (int)Get(window, "_committedFrameCount")!;
        }, DispatcherPriority.Send);
        Thread.Sleep(120);
        RequireAppearance(CommittedFrame(window, render).Count == count, "the old callback submitted no replacement-session frame");
        source.Publish(Playing(3));
        RequireFrame(window, render, count + 1);
    }

    private static void CheckCancellationDuringAudioStart()
    {
        using var audio = new BlockedAudioStart(blockInTryStart: true);
        var source = new OverlayVisorMusicSource(() =>
            new OverlayMusicService(new TestMedia(playing: true), audio, fallbackSource: new NoSound()));
        try
        {
            source.Start();
            RequireAppearance(audio.TryStarting.Wait(3000), "TryStart entered before cancellation");
            source.Stop();
            audio.Release.Set();
            RequireAppearance(audio.Finished.Wait(3000), "capture was stopped after the successful TryStart returned");
            RequireAppearance(audio.Starts == 1 && !audio.IsRunning && source.Current is null,
                "an in-flight successful TryStart did not leave capture or a reading behind");
        }
        finally
        {
            audio.Release.Set();
            RequireAppearance(source.DisposeAsync().AsTask().Wait(5000), "the in-flight start fixture drained");
        }
    }

    private static void Redraw(OverlayCompositionHudWindow window, Dispatcher dispatcher)
    {
        typeof(OverlayCompositionHudWindow)
            .GetMethod("PublishStateToRenderer", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(window, [false]);
        dispatcher.Invoke(() => { }, DispatcherPriority.Background);
    }

    private sealed class CountingMusicSource : IOverlayVisorMusicSource, IAsyncDisposable
    {
        private OverlayVisorMusic? _current;
        private int _starts, _stops, _running;
        public TaskCompletionSource DisposalStarted { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource FinishDisposal { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public int Starts => Volatile.Read(ref _starts);
        public int Stops => Volatile.Read(ref _stops);
        public bool Running => Volatile.Read(ref _running) != 0;
        public OverlayVisorMusic? Current => Volatile.Read(ref _current);
        public event EventHandler? Changed;
        public void Start() { Interlocked.Increment(ref _starts); Volatile.Write(ref _running, 1); }
        public void Stop()
        {
            if (Interlocked.Exchange(ref _running, 0) != 0)
                Interlocked.Increment(ref _stops);
            Volatile.Write(ref _current, null);
        }
        public void Publish(OverlayVisorMusic music, bool notify = true)
        {
            Volatile.Write(ref _current, music);
            if (notify) Changed?.Invoke(this, EventArgs.Empty);
        }

        public async ValueTask DisposeAsync()
        {
            DisposalStarted.TrySetResult();
            await FinishDisposal.Task.ConfigureAwait(false);
            Stop();
        }
    }

    private sealed class TestMedia(bool playing = false) : IOverlayMediaSource
    {
        private int _reads;
        public int Reads => Volatile.Read(ref _reads);
        public ValueTask<OverlayMediaState?> ReadAsync(CancellationToken cancellationToken)
        {
            Interlocked.Increment(ref _reads);
            return ValueTask.FromResult<OverlayMediaState?>(new("fixture", "Fixture", "", null,
                TimeSpan.Zero, TimeSpan.FromMinutes(2), default, playing));
        }
    }

    private sealed class BlockedAudioStart(bool blockInTryStart = false) : IOverlayAudioSource, IDisposable
    {
        public ManualResetEventSlim Resolving { get; } = new();
        public ManualResetEventSlim TryStarting { get; } = new();
        public ManualResetEventSlim Release { get; } = new();
        public ManualResetEventSlim Finished { get; } = new();
        private int _starts;
        private volatile bool _running;
        public int Starts => Volatile.Read(ref _starts);
        public bool IsRunning => _running;
        public bool FailedDuringStartup => false;

        public int? ResolveProcessId(OverlayAudioRequest request)
        {
            Resolving.Set();
            if (!blockInTryStart && !Release.Wait(10000)) throw new TimeoutException("the test did not release process resolution");
            return 42;
        }

        public bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId = null, bool waitForFirstPacket = false)
        {
            TryStarting.Set();
            if (blockInTryStart && !Release.Wait(10000)) throw new TimeoutException("the test did not release TryStart");
            Interlocked.Increment(ref _starts);
            _running = true;
            return true;
        }

        public Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId) =>
            throw new InvalidOperationException("the fixture does not retry");

        public void Stop()
        {
            _running = false;
            if (Resolving.IsSet) Finished.Set();
        }

        public void Dispose()
        {
            Resolving.Dispose();
            TryStarting.Dispose();
            Release.Dispose();
            Finished.Dispose();
        }
    }

    private sealed class NoSound : IOverlayAudioSource
    {
        public bool IsRunning => false;
        public bool FailedDuringStartup => false;
        public int? ResolveProcessId(OverlayAudioRequest request) => null;
        public bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId = null, bool waitForFirstPacket = false) => false;
        public Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId) => Task.FromResult(false);
        public void Stop() { }
    }
}
