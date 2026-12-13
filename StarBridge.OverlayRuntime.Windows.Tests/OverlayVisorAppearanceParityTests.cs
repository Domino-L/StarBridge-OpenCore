using System.IO;
using System.Globalization;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Vortice.DirectWrite;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private static readonly OverlayVisorAppearance[] ParityLooks =
        [
            OverlayVisorAppearance.Default,
#if STARBRIDGE_COMMERCIAL_APPEARANCES
            OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2,
#endif
        ];

    private static readonly string ParityLongName = string.Concat(Enumerable.Repeat("远航先锋 Aster-17 ", 5));
    private static readonly string ParityLongShip = string.Concat(Enumerable.Repeat("重型远程舰队支援船 ", 5));
    private static readonly string ParityLongPlace = string.Concat(Enumerable.Repeat("奥里森轨道补给站外侧停泊区 ", 5));
    private static readonly string ParityLongMessage = string.Concat(Enumerable.Repeat("请沿外侧航线前往集合点，抵达后保持通讯畅通。", 4));

    internal static void DrawLocalMembersLooks(OverlayVisorScene scene)
    {
        using var surface = new AppearanceSurface();
        foreach (var look in ParityLooks)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            var projected = ParityLook(scene with { ShowEvents = false, ShowChat = false, ShowNotice = false }, look);
            ParityRequire(OverlayVisorDraw.DescribeModule(projected, "team", AppearanceTime)?.ReplaceMemberCounts != true,
                "members must keep the shared reason line");
            surface.DrawSettled(renderer, projected);
            Console.WriteLine($"PASS visor local members render {look}");
        }
    }

    internal static void RunAppearanceParity()
    {
        using var surface = new AppearanceSurface();
        var fixture = AppearanceFixture();
        var seed = fixture with
        {
            ShowTeam = false, ShowEvents = false, ShowChat = false, ShowNotice = false,
            EventsPlaced = false, ChatPlaced = false,
            DirectMessage = null, ModuleMotion = false, OpenAt = double.NegativeInfinity,
            CloseAt = double.PositiveInfinity, Style = fixture.Style with { Tilt = 0 },
        };
        var member = new OverlayVisorMember(ParityLongName, ParityLongShip, ParityLongPlace, "",
            OverlayVisorMemberState.InGame, true, true);
        var team = seed with
        {
            ShowTeam = true, Members = [member, member with { Name = "Vega " + ParityLongName, Pinned = false }],
            MembersWidth = 290, MembersAutoWidth = false,
        };
        var events = seed with
        {
            ShowEvents = true, EventsPlaced = true, EventsWidth = 260, EventsTitle = "动态",
            Events = [AppearanceEvents[0] with { Title = ParityLongPlace, Detail = ParityLongMessage }],
        };
        var chat = seed with
        {
            ShowChat = true, ChatPlaced = true, ChatWidth = 260, ChatTitle = "聊天 · 舰队",
            Chat = [new("Aster", ParityLongMessage, 1), new("", ParityLongMessage, 1)],
        };
        var eventsLeft = events with
        {
            Spots = new Dictionary<string, OverlayVisorSpot>(events.Spots) { ["events"] = OverlayVisorSpot.At("L-top") },
        };
        var rally = seed with
        {
            ShowNotice = true, NoticeBody = ParityLongMessage, ModuleMotion = true,
        };
        var shortRally = rally with { NoticeBody = seed.NoticeBody, ModuleMotion = false };
        var shortAnnouncement = shortRally with { NoticeIsRally = false, NoticeTitle = "舰队公告", NoticeTimer = "", NoticeHint = "" };
        var shortChat = chat with { Chat = [new("Aster-Expedition-9", "到", 1)] };
        var leftSide = ParitySide(team, events, shortChat, "L");
        var rightSide = ParitySide(team, events, shortChat, "R");
        var pages = BuildParityPages();
        var passed = 0;
        var failed = 0;
        void Check(string name, Action run)
        {
            try
            {
                run();
                passed++;
                Console.WriteLine("PASS PARITY " + name);
            }
            catch (Exception error)
            {
                failed++;
                Console.WriteLine($"FAIL PARITY {name}: {error}");
            }
        }

        foreach (var look in ParityLooks)
        {
            var appearance = ParityLook(seed, look);
            Check($"{look} appearance dispatch", () =>
                ParityRequire((OverlayVisorDraw.DescribeModule(appearance, "team", AppearanceTime) is null)
                    == (look == OverlayVisorAppearance.Default), "commercial chrome must be present"));
            Check($"{look} member scrolling", () => CheckParityScroll(surface, ParityLook(team, look), "team", 6));
            Check($"{look} chat scrolling", () => CheckParityScroll(surface, ParityLook(chat, look), "chat", 2));
            Check($"{look} settled event detail scrolling", () => CheckParityScroll(surface, ParityLook(events, look), "events", 1));
            Check($"{look} left long event timestamp clipping", () => CheckParityEventTime(surface, ParityLook(eventsLeft, look)));
            Check($"{look} right long event timestamp clipping", () => CheckParityEventTime(surface, ParityLook(events, look)));
            Check($"{look} marquee repeats", () => CheckParityRepeatingScroll(surface,
                ParityLook(chat with { Chat = [chat.Chat[0]] }, look)));
            Check($"{look} width policy", () => CheckParityWidths(surface, look, team, events, shortChat));
            Check($"{look} row counts", () => CheckParityRowCounts(surface, ParityLook(events, look), ParityLook(chat, look)));
            Check($"{look} member pages and pins", () => CheckParityPages(surface, pages, look));
            Check($"{look} chat author and source color", () => CheckParityChatAuthor(surface, ParityLook(shortChat, look)));
            Check($"{look} mirror placement and scale", () => CheckParityMirror(surface, ParityLook(leftSide, look), ParityLook(rightSide, look)));
            Check($"{look} motion disabled", () => CheckParityQuiet(surface, appearance, ParityLook(shortChat, look)));
            Check($"{look} reduced motion input", () => CheckParityMotionPolicy(surface, look, reduced: true));
            Check($"{look} frame rate Off and intro", () => CheckParityMotionPolicy(surface, look, reduced: false));
            foreach (var isRally in new[] { true, false })
            {
                var notice = ParityLook(shortRally with
                {
                    NoticeIsRally = isRally, NoticeBody = seed.NoticeBody,
                    NoticeHint = isRally ? seed.NoticeHint : "",
                }, look);
                var kind = isRally ? "rally" : "announcement";
                Check($"{look} {kind} with motion disabled", () => CheckParityQuietBanner(surface, notice));
                Check($"{look} {kind} shrink before scrolling", () =>
                    CheckParityBannerFit(surface, notice with { NoticeHint = seed.NoticeHint }));
            }
            Check($"{look} team decoration slider", () => CheckParityDecoration(surface, ParityLook(team, look)));
            foreach (var (module, scene) in new[] { ("team", team), ("events", events), ("chat", shortChat), ("top", shortRally) })
                Check($"{look} {module} linear plate coverage", () => CheckLinearPlate(surface, ParityLook(scene, look), module));
            Check($"{look} members plate follows a fixed height, fits an adaptive one", () => CheckShortTeamPlate(surface, ParityLook(team, look)));
            if (look == OverlayVisorAppearance.Default)
                Check("default text bed follows the background slider", () => CheckBackgroundBed(surface, ParityLook(shortChat, look)));
        }

        var output = Path.Combine(Directory.GetCurrentDirectory(), "_cx-renders", "parity");
        Directory.CreateDirectory(output);
        foreach (var (name, scene, only) in new (string, OverlayVisorScene, string?)[]
        {
            ("long-members", team, "team"), ("long-events", events, "events"), ("long-chat", chat, "chat"),
            ("long-events-left", eventsLeft, "events"),
            ("long-rally", rally, "top"), ("short-chat", shortChat, "chat"),
            ("short-rally", shortRally, "top"), ("short-announcement", shortAnnouncement, "top"),
            ("long-rally-hint", rally with { NoticeBody = seed.NoticeBody, NoticeHint = string.Join("　", Enumerable.Repeat(seed.NoticeHint, 6)) }, "top"),
            ("left-side", leftSide, null), ("right-side", rightSide, null),
            ("member-page-1", pages[0], "team"), ("member-page-2", pages[1], "team"), ("member-page-3", pages[2], "team"),
            ("long-announcement", rally with { NoticeIsRally = false, NoticeTitle = "舰队公告", NoticeTimer = "", NoticeHint = "" }, "top"),
            ("empty-members", team with { Members = [], RealtimeUnknown = "实时状态未知" }, "team"),
            ("members-status", team with
            {
                YouAt = "奥里森 · 亚洲", Online = 3, InGame = 1, SameServer = 1,
                Members =
                [
                    new("Aster", "侦察船", "奥里森", "", OverlayVisorMemberState.InGame, true, true, OverlayVisorVitals.Alive, 0.68f),
                    new("Vega", "", "", "应用在线", OverlayVisorMemberState.AppOnly, false, false),
                    new("Draco", "", "", "离开", OverlayVisorMemberState.Away, false, false),
                    new("Lyra", "", "", "离线", OverlayVisorMemberState.Offline, false, false),
                    new("Orion", "", "", "未知", OverlayVisorMemberState.Unknown, false, false),
                ],
            }, "team"),
            ("chat-sources", chat with
            {
                Chat = [new("舰队", "收到", 1, OverlayVisorStyle.Rgb(110, 200, 253)),
                    new("小队", "就绪", 1, OverlayVisorStyle.Rgb(150, 240, 158)), new("", "主舰队消息", 1)],
            }, "chat"),
        })
            Check($"picture {name}", () => SaveParityPicture(surface, scene, only, Path.Combine(output, name + ".png")));

        var comparison = Path.Combine(output, "comparison");
        Directory.CreateDirectory(comparison);
        var bannerSeed = shortRally with { ModuleMotion = true };
        var longHint = string.Join("　", Enumerable.Repeat(seed.NoticeHint, 6));
        var longRally = bannerSeed with { NoticeBody = ParityLongMessage, NoticeHint = longHint };
        var longAnnouncement = longRally with { NoticeIsRally = false, NoticeTitle = "舰队公告", NoticeTimer = "" };
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        Check("nightshade scrolling keycaps follow the decoration opacity", () =>
        {
            byte[] Marquee(float decoration)
            {
                var scene = ParityLook(longRally with { NoticeBody = seed.NoticeBody }, OverlayVisorAppearance.Alternate) with
                {
                    ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["top"] = new(1, 1, decoration) },
                };
                using var renderer = ParityRenderer(surface, "top");
                surface.Draw(renderer, scene, 0);
                ParityRequire(ParityLayerValue<OverlayVisorDraw.ScrollField[]>(renderer, "top", "Scrolls").Length > 0, "the long hint scrolls");
                return new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "top"), "Marquee").Raw;
            }
            var hidden = Marquee(0);
            var shown = Marquee(1);
            // Only the keycap frames depend on the decoration opacity: the pixels that change between 1 and 0 are those frames.
            var frame = 0;
            var frameOnBackground = 0;
            for (var i = 0; i < shown.Length; i += 4)
            {
                if (BitConverter.ToUInt32(shown, i) == BitConverter.ToUInt32(hidden, i)) continue;
                frame++;
                if (hidden[i + 3] == 0) frameOnBackground++;
            }
            ParityRequire(frame > 0, "decoration 1 draws keycap frames in the scrolling hint");
            // At 0 the frame pixels are the cleared background (transparent); only where a frame touches a key glyph does the
            // glyph remain, so allow a small share for antialiased glyph edges.
            ParityRequire(frameOnBackground >= frame * 0.9,
                $"decoration 0 leaves the keycap frame pixels as background ({frameOnBackground}/{frame})");
        });
#endif
        foreach (var (name, scene) in new[]
        {
            ("long-rally", longRally),
            ("long-rally-hint", longRally with { NoticeBody = seed.NoticeBody }),
            ("long-announcement", longAnnouncement),
            ("banner-丙-中等", bannerSeed),
            ("banner-丙-超长", longRally),
        })
            Check($"comparison {name}", () => SaveParityPicture(surface, scene, "top", Path.Combine(comparison, name + ".png"),
                bannerMotionSample: true, middleBanner: name == "banner-丙-中等"));

        Console.WriteLine("EXPECTED PARITY P3-01: Nightshade and Verdict show minutes and page markers above the members module");
        Console.WriteLine("EXPECTED PARITY P3-02: Nightshade and Verdict have appearance-specific module motion");
        Console.WriteLine($"SUMMARY PARITY passed={passed} known=0 failed={failed}");
        Environment.ExitCode = failed == 0 ? 0 : 1;
    }

    private static OverlayVisorScene ParityLook(OverlayVisorScene scene, OverlayVisorAppearance look) =>
        scene with { Style = scene.Style with { Appearance = look } };

    private static void ParityRequire(bool pass, string message)
    {
        if (!pass) throw new InvalidOperationException(message);
    }

    private static OverlayVisorRenderer ParityRenderer(AppearanceSurface surface, string? only = null) =>
        new(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = only };

    private static T ParityLayerValue<T>(OverlayVisorRenderer renderer, string id, string field) =>
        (T)Get(AppearanceLayer(renderer, id), field)!;

    private static void CheckParityScroll(AppearanceSurface surface, OverlayVisorScene scene, string id, int minimumFields)
    {
        using var renderer = ParityRenderer(surface, id);
        surface.Draw(renderer, scene, 0);
        var fields = ParityLayerValue<OverlayVisorDraw.ScrollField[]>(renderer, id, "Scrolls");
        ParityRequire(fields.Length >= minimumFields, $"{id} registers {fields.Length} overflow fields, expected at least {minimumFields}");
        var width = ParityLayerValue<float>(renderer, id, "ContentWidth");
        ParityRequire(fields.All(f => f.X >= -0.01f && f.W > 0 && f.X + f.W <= width + 0.01f && f.TextW > f.W),
            $"{id} clip rectangles stay within the module");

        string Offsets() => ParityLayerValue<string>(renderer, id, "ScrollKey").Split('|')[0];
        var before = Offsets();
        var first = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, id), "Marquee").Raw;
        surface.Draw(renderer, scene, 2.2);
        var moving = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, id), "Marquee").Raw;
        ParityRequire(before != Offsets() && !first.AsSpan().SequenceEqual(moving), $"{id} time change moves rendered glyphs");

        var fromStart = OverlayVisorDraw.DescribeModule(scene, id, AppearanceTime) is not null;
        var advances = new double[fields.Length];
        var returns = new double[fields.Length];
        var worstConcurrent = 0;
        var playbackComplete = 0.0;
        for (var tick = 23; tick < 10000; tick++)
        {
            var t = tick * 0.1;
            var offsets = OverlayVisorRenderer.ScrollOffsets(fields, t, fromStart);
            worstConcurrent = Math.Max(worstConcurrent, offsets.Count(offset => offset > 0));
            for (var i = 0; i < offsets.Length; i++)
            {
                if (advances[i] == 0 && offsets[i] > 4) advances[i] = t;
                if (advances[i] > 0 && returns[i] == 0 && offsets[i] == 0) returns[i] = t;
            }
            if (returns.All(time => time > 0))
            {
                playbackComplete = t;
                break;
            }
        }
        ParityRequire(playbackComplete > 0 && worstConcurrent <= 2, $"{id} every field advances and returns, with at most two offsets");
        foreach (var t in advances.Concat(returns).Distinct().Order())
        {
            surface.Draw(renderer, scene, t);
            var offsets = Offsets().Split(',');
            for (var i = 0; i < fields.Length; i++)
            {
                if (advances[i] == t) ParityRequire(offsets[i] != "0", $"{id} field {i} has a real advance at {t:F1}s");
                if (returns[i] == t) ParityRequire(offsets[i] == "0", $"{id} field {i} returns to zero at {t:F1}s");
            }
        }
    }

    private static void CheckParityRepeatingScroll(AppearanceSurface surface, OverlayVisorScene chat)
    {
        using var renderer = ParityRenderer(surface, "chat");
        surface.Draw(renderer, chat, 0);
        var fields = ParityLayerValue<OverlayVisorDraw.ScrollField[]>(renderer, "chat", "Scrolls");
        ParityRequire(fields.Length == 1, "fixture must have a single overflowing message");
        var initial = ParityLayerValue<string>(renderer, "chat", "ScrollKey");
        var distance = fields[0].TextW - fields[0].W + 8;
        var end = 1.75 + distance / 28 + 1 + distance / 84;
        surface.Draw(renderer, chat, end + 0.2);
        ParityRequire(initial == ParityLayerValue<string>(renderer, "chat", "ScrollKey"), "the first round returns to its start");
        surface.Draw(renderer, chat, end + 2.2);
        ParityRequire(initial != ParityLayerValue<string>(renderer, "chat", "ScrollKey"),
            "unchanged long chat advances in the second round");
        if (chat.Style.Appearance != OverlayVisorAppearance.Default)
        {
            var changed = chat with { Chat = [chat.Chat[0] with { Text = ParityLongMessage + "新" }] };
            surface.Draw(renderer, changed, end + 2.4);
            ParityRequire(initial == ParityLayerValue<string>(renderer, "chat", "ScrollKey"),
                "changed commercial text restarts at its leading edge");
        }
    }

    private static void CheckParityEventTime(AppearanceSurface surface, OverlayVisorScene events)
    {
        using var renderer = ParityRenderer(surface, "events");
        var row = events.Events[0];
        byte[] Text(OverlayVisorEvent input, double now)
        {
            surface.Draw(renderer, events with { Events = [input] }, now);
            return new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "events"), "TextCombined").Raw;
        }
        var shortTitle = row with { Title = "同服" };
        ParityRequire(!Text(shortTitle, 10).AsSpan().SequenceEqual(Text(shortTitle with { Time = "21:59" }, 11)),
            "the short-title control draws the timestamp");
        ParityRequire(Text(row, 12).AsSpan().SequenceEqual(Text(row with { Time = "21:59" }, 13)),
            "an overflowing title clips its timestamp without changing the title pixels");
    }

    private static OverlayVisorScene ParitySide(OverlayVisorScene team, OverlayVisorScene events, OverlayVisorScene chat, string side) =>
        team with
        {
            ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..2], EventsWidth = events.EventsWidth,
            ShowChat = true, ChatPlaced = true, Chat = chat.Chat, ChatWidth = chat.ChatWidth,
            Spots = new Dictionary<string, OverlayVisorSpot>
            {
                ["events"] = OverlayVisorSpot.At($"{side}-top"),
                ["team"] = OverlayVisorSpot.At($"{side}-mid"),
                ["chat"] = OverlayVisorSpot.At($"{side}-bottom"),
            },
        };

    private static void CheckParityMirror(AppearanceSurface surface, OverlayVisorScene left, OverlayVisorScene right)
    {
        using var l = ParityRenderer(surface);
        using var r = ParityRenderer(surface);
        surface.DrawSettled(l, left);
        surface.DrawSettled(r, right);
        var layoutWidth = AppearanceWidth / (AppearanceHeight / 1080f);
        foreach (var id in new[] { "team", "events", "chat" })
        {
            var w = l.Sizes[id].W;
            ParityRequire(!ParityLayerValue<bool>(l, id, "Right") && ParityLayerValue<bool>(r, id, "Right") &&
                MathF.Abs(l.Positions[id].X + r.Positions[id].X + w - layoutWidth) < 0.01f,
                $"{id} mirrors its horizontal anchor");
        }
        var leftFields = ParityLayerValue<OverlayVisorDraw.ScrollField[]>(l, "team", "Scrolls");
        var rightFields = ParityLayerValue<OverlayVisorDraw.ScrollField[]>(r, "team", "Scrolls");
        var teamWidth = ParityLayerValue<float>(r, "team", "ContentWidth");
        ParityRequire(leftFields.Length > 0 && leftFields.Length == rightFields.Length &&
            leftFields.Zip(rightFields).All(pair => MathF.Abs(pair.First.X + pair.Second.X + pair.First.W - teamWidth) < 0.01f),
            "member fields mirror inside the module");
        var size = l.Sizes["team"];
        surface.Draw(l, left with { Style = left.Style with { SizeFactor = left.Style.SizeFactor * 1.2f } }, 21);
        ParityRequire(l.Sizes["team"].W > size.W && l.Sizes["team"].H > size.H, "module dimensions follow visor scale");
    }

    private static void CheckParityWidths(AppearanceSurface surface, OverlayVisorAppearance look,
        OverlayVisorScene team, OverlayVisorScene events, OverlayVisorScene chat)
    {
        var shortMembers = new[] { team.Members[0] with { Name = "A", Ship = "R", Place = "O" } };
        foreach (var (id, small, large, fixedWidth) in new (string, OverlayVisorScene, OverlayVisorScene, float)[]
        {
            ("team", team with { Members = shortMembers, MembersAutoWidth = true }, team with { MembersAutoWidth = true }, team.MembersWidth),
            ("events", events with { Events = AppearanceEvents[..1], EventsAutoWidth = true }, events with { EventsAutoWidth = true }, events.EventsWidth),
            ("chat", chat with { ChatAutoWidth = true }, chat with { ChatAutoWidth = true, Chat = [new("Aster", ParityLongMessage, 1)] }, chat.ChatWidth),
        })
        {
            float Width(OverlayVisorScene scene)
            {
                using var renderer = ParityRenderer(surface, id);
                surface.DrawSettled(renderer, ParityLook(scene, look));
                return ParityLayerValue<float>(renderer, id, "ContentWidth");
            }
            OverlayVisorScene Fixed(OverlayVisorScene scene) => scene with
            {
                MembersAutoWidth = false, EventsAutoWidth = false, ChatAutoWidth = false,
            };
            var narrow = Width(small);
            var wide = Width(large);
            ParityRequire(wide > narrow && narrow > 0 && wide <= fixedWidth + 0.01f,
                $"{id} auto width {narrow:F1} → {wide:F1}, design limit {fixedWidth:F1}");
            ParityRequire(Math.Abs(Width(Fixed(small)) - fixedWidth) < 0.01f &&
                Math.Abs(Width(Fixed(large)) - fixedWidth) < 0.01f, $"{id} fixed width stays at {fixedWidth}");
        }
    }

    private static void CheckParityRowCounts(AppearanceSurface surface, OverlayVisorScene events, OverlayVisorScene chat)
    {
        foreach (var (id, one, three, expected) in new (string, OverlayVisorScene, OverlayVisorScene, Func<int, float>)[]
        {
            ("events", events with { Events = AppearanceEvents[..1] }, events with { Events = AppearanceEvents[..3] }, OverlayVisorDraw.EventsBoxHeight),
            ("chat", chat with { Chat = [new("A", "收到", 1)] },
                chat with { Chat = [new("A", "收到", 1), new("B", "了解", 1), new("", "就绪", 1)] }, OverlayVisorDraw.ChatBoxHeight),
        })
        {
            using var renderer = ParityRenderer(surface, id);
            foreach (var (scene, count) in new[] { (one, 1), (three, 3), (one, 1) })
            {
                surface.Draw(renderer, scene, 10 + renderer.Redraws);
                ParityRequire(Math.Abs(ParityLayerValue<float>(renderer, id, "ContentH") - expected(count)) < 0.01f,
                    $"{id} measures {count} visible rows after list change");
            }
        }
    }

    private static void CheckParityQuiet(AppearanceSurface surface, OverlayVisorScene hidden, OverlayVisorScene shown)
    {
        using var renderer = ParityRenderer(surface, "chat");
        surface.Draw(renderer, hidden, 100);
        surface.Draw(renderer, shown, 101);
        var initial = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        var redraws = renderer.Redraws;
        ParityRequire(!renderer.Animating(101), "disabled module motion requests no frame on appear");
        surface.Draw(renderer, shown, 101.2);
        var later = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        ParityRequire(initial.AsSpan().SequenceEqual(later) && renderer.Redraws == redraws && !renderer.Animating(101.2),
            "disabled module motion has stable pixels and no follow-up redraw");
        surface.Draw(renderer, hidden, 102);
        ParityRequire(!renderer.Animating(102) && !renderer.Positions.ContainsKey("chat"),
            "hidden chat leaves the layout immediately");
    }

    private static void CheckParityDecoration(AppearanceSurface surface, OverlayVisorScene team)
    {
        byte[] Paint(float level)
        {
            using var renderer = ParityRenderer(surface, "team");
            var look = new OverlayVisorModuleOpacity(0, 0, level);
            surface.DrawSettled(renderer, team with { ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["team"] = look } });
            return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        }
        var zero = Paint(0);
        var full = Paint(1);
        ParityRequire(!zero.AsSpan().SequenceEqual(full), "decoration slider changes rendered pixels");
    }

    private static void CheckLinearPlate(AppearanceSurface surface, OverlayVisorScene scene, string module)
    {
        foreach (var opacity in new[] { 0f, 0.35f, 1f })
        {
            using var renderer = ParityRenderer(surface, module);
            surface.DrawSettled(renderer, scene with
            {
                Style = scene.Style with { ModuleAtmosphere = scene.Style.Appearance == OverlayVisorAppearance.Alternate },
                ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { [module] = new(0, opacity, 0) },
            });
            var mask = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, module), "HazeMask").Raw;
            var peak = 0;
            for (var i = 3; i < mask.Length; i += 4) peak = Math.Max(peak, mask[i]);
            ParityRequire(Math.Abs(peak - opacity * 255) <= 1, $"{module} opacity {opacity} has pixel alpha {peak}");
            if (module == "top" && opacity == 1 && scene.Style.Appearance == OverlayVisorAppearance.Alternate2)
            {
                var interior = Array.FindIndex(mask, 0, b => b == 255);
                ParityRequire(interior >= 3 && interior % 4 == 3 && mask[interior - 3] <= 5 &&
                    mask[interior - 2] <= 5 && mask[interior - 1] <= 5, "the verdict rally is filled with its near-black plate");
            }
        }
    }

    private static void CheckShortTeamPlate(AppearanceSurface surface, OverlayVisorScene team)
    {
        using var renderer = ParityRenderer(surface, "team");
        surface.DrawSettled(renderer, team with
        {
            Members = [.. team.Members, team.Members[^1] with { Name = "Draco" }],
            MembersAutoHeight = false, MembersHeight = 554, PageLabel = "",
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["team"] = new(1, 1, 1) },
        });
        var pixels = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "team"), "HazeMask");
        byte Alpha(float y)
        {
            var (x, row) = pixels.Point(100, y);
            return (byte)(pixels.PixelOrTransparent(x, row) >> 24);
        }
        // 11-29 (user: "怎么浮层高度又开始自适应了"): with the height fixed the plate keeps that height, so the space
        // below three rows is covered too; D361's plate-fits-content applies only to an adaptive height.
        ParityRequire(Alpha(185) > 230 && Alpha(310) > 230 && Alpha(500) > 230, "a fixed members height keeps the plate at that height with three rows");
        using var adaptive = ParityRenderer(surface, "team");
        surface.DrawSettled(adaptive, team with
        {
            Members = [.. team.Members, team.Members[^1] with { Name = "Draco" }],
            MembersAutoHeight = true, PageLabel = "",
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["team"] = new(1, 1, 1) },
        });
        pixels = new AppearanceLayerPixels(surface, AppearanceLayer(adaptive, "team"), "HazeMask");
        // rows sit closer without a fixed height (40 apart), so the plate is sampled higher up
        ParityRequire(Alpha(150) > 230 && Alpha(310) == 0, "an adaptive members height ends the plate at the last row (D361)");
    }

    private static void CheckBackgroundBed(AppearanceSurface surface, OverlayVisorScene chat)
    {
        using var renderer = ParityRenderer(surface, "chat");
        int Peak(float opacity)
        {
            surface.DrawSettled(renderer, chat with
            {
                ChatPlate = false,
                ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["chat"] = new(1, opacity, 0) },
            });
            var pixels = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "chat"), "Combined").Raw;
            var alpha = 0;
            for (var i = 3; i < pixels.Length; i += 4) alpha = Math.Max(alpha, pixels[i]);
            return alpha;
        }
        // D375 A: the bed follows the background but keeps half strength (TextBedFloor) below 17.5 %, full from 35 %
        var (zero, low, mid, full, solid) = (Peak(0), Peak(0.10f), Peak(0.26f), Peak(0.35f), Peak(1));
        ParityRequire(OverlayVisorRenderer.TextBedFloor == 0.5f && zero > 0 && zero == low && Math.Abs(zero - full / 2) <= 3
            && mid > zero && mid < full && full == solid,
            FormattableString.Invariant($"the text bed keeps half strength with no background and is full from 35% ({zero}/{low}/{mid}/{full}/{solid})"));
    }

    private static OverlayVisorScene[] BuildParityPages()
    {
        var selection = new OverlayRosterSelectionSettings(PinnedAccountIds: [Player(0).AccountId!],
            OverflowMode: OverlayRosterOverflowMode.Rotate, UserRowLimit: 11);
        using var window = Window(30, AppearanceWidth, AppearanceHeight, selectionOverride: selection);
        var model = Get(window, "_viewModel")!;
        var result = new List<OverlayVisorScene>();
        for (var page = 0; page < 3; page++)
        {
            if (page > 0) Call(model, "AdvanceMemberPage");
            var projected = (OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!;
            result.Add(projected with { ModuleMotion = false, ShowTeam = true, ShowChat = false, ShowEvents = false, ShowNotice = false });
        }
        return [.. result];
    }

    private static void CheckParityPages(AppearanceSurface surface, OverlayVisorScene[] pages, OverlayVisorAppearance look)
    {
        using var renderer = ParityRenderer(surface, "team");
        byte[] Text() => new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "team"), "TextCombined").Raw;
        var rows = new HashSet<string>();
        var pin = Player(0).Callsign;
        for (var index = 0; index < pages.Length; index++)
        {
            var scene = ParityLook(pages[index], look);
            ParityRequire(scene.PageCount >= 3 && scene.PageIndex == index && scene.Members[0].Pinned && scene.Members[0].Name == pin &&
                scene.Members.Skip(1).All(row => !row.Pinned && rows.Add(row.Name)), $"projected page {index + 1} has its own rows and the pinned member");
            surface.Draw(renderer, scene, 20 + index);
            var text = Text();
            var chrome = OverlayVisorDraw.DescribeModule(scene, "team", AppearanceTime);
            if (chrome is not null)
            {
                ParityRequire(scene.PageCount == 3
                    ? chrome.PageSquares == 3 && chrome.ActiveSquare == index
                    : chrome.PageText == $"{index + 1}/{scene.PageCount} 页", $"commercial page readout {index + 1}");
            }
            else
            {
                surface.Draw(renderer, scene with { PageLabel = " " }, 20.1 + index);
                ParityRequire(!text.AsSpan().SequenceEqual(Text()), $"default page {index + 1} draws its footer");
            }
            surface.Draw(renderer, scene with { Members = [.. scene.Members.Skip(1)] }, 20.2 + index);
            ParityRequire(!text.AsSpan().SequenceEqual(Text()), $"page {index + 1} renders its pinned member");
        }
    }

    private static void CheckParityChatAuthor(AppearanceSurface surface, OverlayVisorScene chat)
    {
        using var renderer = ParityRenderer(surface, "chat");
        byte[] Text(OverlayVisorChatLine line, double now)
        {
            surface.Draw(renderer, chat with { Chat = [line] }, now);
            return new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "chat"), "TextCombined").Raw;
        }
        using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
        var author = Enumerable.Range(6, 40).Select(n => new string('W', n)).First(name =>
            painter.Measure(name, true, Vortice.DirectWrite.FontWeight.SemiBold, 16) > chat.ChatWidth / 2 + 20);
        var line = chat.Chat[0] with { Who = author };
        var full = Text(line, 10);
        ParityRequire(!full.AsSpan().SequenceEqual(Text(line with { Who = author[..^1] + "M" }, 11)),
            "short chat body leaves room for the last author glyph beyond half of the panel");
        var longAuthor = new string('W', 70);
        var shortened = Text(line with { Who = longAuthor + "A" }, 12);
        ParityRequire(shortened.AsSpan().SequenceEqual(Text(line with { Who = longAuthor + "B" }, 13)),
            "overflowing chat author tail is truncated");
        ParityRequire(!full.AsSpan().SequenceEqual(Text(line with { SourceColor = OverlayVisorStyle.Rgb(230, 140, 31) }, 14)) &&
            !full.AsSpan().SequenceEqual(Text(line with { Who = "" }, 15)), "source color and unnamed author change actual text-layer pixels");
    }

    private static void CheckParityMotionPolicy(AppearanceSurface surface, OverlayVisorAppearance look, bool reduced)
    {
        using var window = Window(3, AppearanceWidth, AppearanceHeight, tweak: settings => settings with
        {
            EnableStartupTransition = !reduced,
            AnimationFrameRate = reduced ? OverlayAnimationFrameRate.Fps60 : OverlayAnimationFrameRate.Off,
        });
        window.VisorModuleMotionOverride = !reduced;
        var scene = ParityLook((OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!, look);
        ParityRequire(scene.ModuleMotion != reduced && scene.ModuleFrameRateOff != reduced, "window projects each motion input");
        var allowed = !reduced;
        if (allowed) ParityRequire(Call(window, "VisorTransitionAllowed", look) is true, "FPS Off allows independent startup");
        using var renderer = ParityRenderer(surface, "team");
        scene = scene with
        {
            ShowTeam = true, ShowEvents = false, ShowChat = false, ShowNotice = false,
            OpenAt = allowed ? 10 : double.NegativeInfinity,
            Members = [new("Aster", "船", "港", "", OverlayVisorMemberState.InGame, false, false)],
        };
        surface.Draw(renderer, scene, 10);
        surface.Draw(renderer, scene, 10.1);
        ParityRequire(allowed ? renderer.IntroFrames > 0 && renderer.Animating(10.1)
            : renderer.IntroFrames == 0 && !renderer.Animating(10.1),
            allowed ? "FPS Off still allows intro when startup transition is separately enabled" : "static renderer requests no follow-up frame");
    }

    private static void CheckParityQuietBanner(AppearanceSurface surface, OverlayVisorScene notice)
    {
        using var renderer = ParityRenderer(surface, "top");
        surface.Draw(renderer, notice, 10);
        var first = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        surface.Draw(renderer, notice, 10.3);
        var later = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        ParityRequire(!renderer.Animating(10.3) && first.AsSpan().SequenceEqual(later),
            "banner stays static with ModuleMotion=false");
    }

    private static float ParityBannerWidth(OverlayVisorScene notice) =>
        notice.Style.Appearance == OverlayVisorAppearance.Alternate ||
        notice.Style.Appearance == OverlayVisorAppearance.Alternate2 && notice.NoticeIsRally ? 636 : OverlayVisorDraw.NoticePlateWidth;

    private static OverlayVisorScene ParityMediumBanner(OverlayVisorPainter painter, OverlayVisorScene notice)
    {
        var width = ParityBannerWidth(notice);
        var start = notice.NoticeIsRally ? 30 : 24;
        const string keys = "Ctrl+Alt+Y";
        var night = notice.Style.Appearance == OverlayVisorAppearance.Alternate;
        float BodyWidth(string text, int size) => painter.Measure(text, false, FontWeight.SemiBold, size);
        float HintWidth(string label, int size) => night
            ? keys.Split('+').Sum(key => painter.Measure(key, true, FontWeight.SemiBold, size - 1) + 16) +
                4 + painter.Measure(label, false, FontWeight.Medium, size)
            : painter.Measure($"{keys} {label}", false, FontWeight.Medium, size);
        string Pick(Func<int, string> text, Func<string, int, float> measure, int initial, int minimum) =>
            Enumerable.Range(1, ParityLongMessage.Length).Select(text)
                .First(value => measure(value, initial) > width && measure(value, minimum) <= width);

        return notice with
        {
            NoticeBody = Pick(count => $"「{ParityLongMessage[..count]}」", BodyWidth, start, 20),
            NoticeHint = $"{keys} {Pick(count => ParityLongMessage[..count], HintWidth, 14, 12)}",
        };
    }

    private static void CheckParityBannerFit(AppearanceSurface surface, OverlayVisorScene notice)
    {
        using var renderer = ParityRenderer(surface, "top");
        var painter = (OverlayVisorPainter)Get(renderer, "_p")!;
        var fits = (Dictionary<OverlayVisorPainter.NoticeFitKey, (float Size, float Width)>)Get(painter, "_noticeFits")!;
        var width = ParityBannerWidth(notice);
        var start = notice.NoticeIsRally ? 30 : 24;
        var medium = ParityMediumBanner(painter, notice);
        var longNotice = notice with
        {
            NoticeBody = ParityLongMessage,
            NoticeHint = string.Join("　", Enumerable.Repeat(notice.NoticeHint, 6)),
        };

        OverlayVisorDraw.ScrollField[] Fields() => ParityLayerValue<OverlayVisorDraw.ScrollField[]>(renderer, "top", "Scrolls");
        (float Size, float Width) Fit(int minimum) => fits.Single(pair => pair.Key.Minimum == minimum).Value;
        void Draw(OverlayVisorScene scene, double now)
        {
            fits.Clear();
            surface.Draw(renderer, scene, now);
        }

        Draw(notice, 0);
        ParityRequire(Fields().Length == 0 && Fit(20).Size == start && Fit(12).Size == 14 &&
            Fit(20).Width <= width && Fit(12).Width <= width, "short body and hint use their starting sizes");

        Draw(medium with { ModuleMotion = true }, 1);
        var body = Fit(20);
        var hint = Fit(12);
        ParityRequire(Fields().Length == 0 && body.Size >= 20 && body.Size < start && body.Width <= width &&
            hint.Size >= 12 && hint.Size < 14 && hint.Width <= width, "medium fields fit at smaller sizes without scrolling");
        surface.Draw(renderer, medium with { ModuleMotion = true }, 3);
        var rendered = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "top"), "TextCombined").Raw;
        surface.Draw(renderer, medium with { ModuleMotion = true }, 5);
        ParityRequire(rendered.AsSpan().SequenceEqual(new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "top"), "TextCombined").Raw),
            "the medium text stays in place");

        Draw(medium with { ModuleMotion = true, NoticeHint = longNotice.NoticeHint }, 6);
        ParityRequire(Fields() is [{ Order: 1 }] && Fit(20) == body, "only the overflowing hint scrolls");
        Draw(longNotice with { ModuleMotion = true, NoticeHint = medium.NoticeHint }, 7);
        ParityRequire(Fields() is [{ Order: 0 }] && Fit(12) == hint, "only the overflowing body scrolls");

        Draw(longNotice with { ModuleMotion = true }, 8);
        var fields = Fields();
        ParityRequire(fields.Length == 2 && fields.Select(field => field.Order).SequenceEqual([0, 1]) &&
            fields[0].Run.Size == 20 && fields[1].Run.Size == 12 &&
            fields.All(field => field.TextW > field.W && field.W == width && field.X * 2 + field.W == OverlayVisorDraw.TopWidth),
            "both long fields scroll at their minimum size in centered clips inside the banner");
        surface.Draw(renderer, longNotice with { ModuleMotion = true }, 10.2);
        var marquee = new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "top"), "Marquee");
        var left = fields[0].X;
        var right = left + width;
        ParityRequire(marquee.Area(0, 0, left - 2, 180)
            .Concat(marquee.Area(right + 2, 0, OverlayVisorDraw.TopWidth, 180))
            .All(pixel => marquee.PixelOrTransparent(pixel.X, pixel.Y) == 0), "marquee has no pixels outside the horizontal clip");
        CheckParityQuietBanner(surface, longNotice);
        CheckParityScroll(surface, longNotice with { ModuleMotion = true }, "top", 2);
        Console.WriteLine($"BANNER {notice.Style.Appearance} rally={notice.NoticeIsRally} short={start}/14 medium={body.Size}/{hint.Size} long=20/12");
    }

    private static void SaveParityPicture(AppearanceSurface surface, OverlayVisorScene scene, string? only, string path,
        bool bannerMotionSample = false, bool middleBanner = false)
    {
        var frames = new List<byte[]>();
        foreach (var look in ParityLooks)
        {
            using var renderer = ParityRenderer(surface, only);
            var sample = ParityLook(scene, look);
            if (middleBanner)
                sample = ParityMediumBanner((OverlayVisorPainter)Get(renderer, "_p")!, sample);
            if (bannerMotionSample)
            {
                surface.Draw(renderer, sample, 0);
                surface.Draw(renderer, sample, 3.25);
            }
            else
            {
                surface.DrawSettled(renderer, sample);
                surface.Draw(renderer, sample, 900);
            }
            frames.Add(ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight));
        }

        var left = AppearanceWidth;
        var top = AppearanceHeight;
        var right = 0;
        var bottom = 0;
        foreach (var frame in frames)
        for (var y = 0; y < AppearanceHeight; y++)
        for (var x = 0; x < AppearanceWidth; x++)
        {
            if (frame[(y * AppearanceWidth + x) * 4 + 3] < 12) continue;
            left = Math.Min(left, x);
            top = Math.Min(top, y);
            right = Math.Max(right, x + 1);
            bottom = Math.Max(bottom, y + 1);
        }
        ParityRequire(left < right && top < bottom, "at least one visible frame");
        const int margin = 14, gutter = 8;
        left = Math.Max(0, left - margin); top = Math.Max(0, top - margin);
        right = Math.Min(AppearanceWidth, right + margin); bottom = Math.Min(AppearanceHeight, bottom + margin);
        var cell = right - left;
        var width = frames.Count * cell + (frames.Count - 1) * gutter;
        const int headerHeight = 30;
        var height = bottom - top + headerHeight;
        var pixels = new byte[width * height * 4];
        for (var y = headerHeight; y < height; y++)
        for (var x = 0; x < width; x++)
        {
            var column = x / (cell + gutter);
            var inner = x % (cell + gutter);
            var target = (y * width + x) * 4;
            var source = ((y - headerHeight + top) * AppearanceWidth + inner + left) * 4;
            var frame = frames[column];
            var hasPanel = inner < cell;
            var remaining = hasPanel ? 255 - frame[source + 3] : 255;
            pixels[target] = (byte)((hasPanel ? frame[source] : 0) + 24 * remaining / 255);
            pixels[target + 1] = (byte)((hasPanel ? frame[source + 1] : 0) + 18 * remaining / 255);
            pixels[target + 2] = (byte)((hasPanel ? frame[source + 2] : 0) + 12 * remaining / 255);
            pixels[target + 3] = 255;
        }
        var header = new DrawingVisual();
        using (var drawing = header.RenderOpen())
        {
            drawing.DrawRectangle(new SolidColorBrush(System.Windows.Media.Color.FromRgb(12, 18, 24)), null,
                new System.Windows.Rect(0, 0, width, headerHeight));
            string[] labels = ["默认面罩", "夜影", "裁决"];
            for (var column = 0; column < labels.Length; column++)
            {
                var label = new FormattedText(labels[column], CultureInfo.GetCultureInfo("zh-CN"),
                    System.Windows.FlowDirection.LeftToRight, new Typeface("Microsoft YaHei UI"), 14, Brushes.White, 1);
                drawing.DrawText(label, new System.Windows.Point(column * (cell + gutter) + Math.Max(0, (cell - label.Width) / 2), 5));
            }
        }
        var headerBitmap = new RenderTargetBitmap(width, headerHeight, 96, 96, PixelFormats.Pbgra32);
        headerBitmap.Render(header);
        headerBitmap.CopyPixels(pixels, width * 4, 0);
        var bitmap = BitmapSource.Create(width, height, 96, 96, PixelFormats.Pbgra32, null, pixels, width * 4);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var file = File.Create(path);
        encoder.Save(file);
        Console.WriteLine($"PNG {Path.GetFileName(path)} {width}x{height}");
    }
}
