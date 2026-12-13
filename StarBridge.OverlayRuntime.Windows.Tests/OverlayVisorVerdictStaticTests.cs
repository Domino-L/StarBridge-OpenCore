using System.IO;
using System.Numerics;
using Vortice.Direct2D1;
using Vortice.DirectWrite;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private static OverlayVisorScene VerdictAppearance(OverlayVisorScene scene) =>
        scene with { Style = scene.Style with { Appearance = OverlayVisorAppearance.Alternate2 } };

    private static IEnumerable<(string Name, OverlayVisorScene Scene)> VerdictStillScenes()
    {
        var scene = AppearanceFixture() with { MembersAutoHeight = true };
        var roster = scene.Members[0] with { Ship = "轻型货船", Place = "奥里森" };
        OverlayVisorMember[] Members(int count) =>
            [.. Enumerable.Range(1, count).Select(i => roster with { Name = $"成员 {i}", Pinned = i <= 2 })];

        foreach (var count in new[] { 1, 3, 5 })
            yield return ($"events-{count}", scene with { ShowTeam = false, ShowEvents = true, Events = AppearanceEvents[..count] });
        foreach (var pages in new[] { 1, 2, 3, 12 })
        {
            var index = Math.Min(pages, 4) - 1;
            yield return ($"pages-{pages}", scene with
            {
                Members = Members(4), PageIndex = index, PageCount = pages,
                PageLabel = pages == 1 ? "" : $"第 {index + 1} / {pages} 页",
            });
        }
        yield return ("members-short", scene with { Members = Members(1) });
        yield return ("members-long", scene with { Members = Members(8) });
        yield return ("chat", scene with { ShowTeam = false, ShowChat = true, ChatPlate = true });
        yield return ("rally", scene with { ShowTeam = false, ShowNotice = true });
    }

    internal static void VerdictStaticPictures(string output)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        void Capture(string name, OverlayVisorScene fixture)
        {
            var verdict = VerdictAppearance(fixture);
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, verdict);
            Save(surface.Context, surface.Bitmap, null, AppearanceWidth, AppearanceHeight,
                Path.Combine(output, $"verdict-{name}.png"));
        }

        foreach (var (name, fixture) in VerdictStillScenes())
        {
            Capture(name, fixture);
            var group = name switch
            {
                "events-3" => "events",
                "members-short" => "team",
                "chat" => "chat",
                _ => null,
            };
            if (group is null) continue;
            foreach (var (side, anchor) in new[] { ("left", "L"), ("right", "R") })
                Capture($"plate-{name}-{side}", fixture with
                {
                    Spots = new Dictionary<string, OverlayVisorSpot>
                    {
                        [group] = OverlayVisorSpot.At($"{anchor}-mid"),
                    },
                    ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>
                    {
                        [group] = OverlayVisorModuleOpacity.Full,
                    },
                });
        }
    }

    internal static void RunVerdictStatic()
    {
        CheckAppearanceTable();
        var built = OverlaySkinCatalog.IsVisorAppearance(OverlaySkin.Verdict);
        var saved = OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Verdict };
        var parsed = OverlayDisplaySettings.Parse(saved.Serialize());
        var grants = new[] { OverlaySkinCatalog.VerdictEntitlement };
        foreach (var owned in new[] { false, true })
        {
            var resolved = OverlaySkinCatalog.ResolveForDrawing(parsed, owned ? grants : []);
            var expected = owned && built ? OverlayVisorAppearance.Alternate2 : OverlayVisorAppearance.Default;
            RequireAppearance(resolved.Settings.Skin == OverlaySkin.Visor &&
                OverlaySkinCatalog.VisorAppearanceOf(resolved.Settings) == expected &&
                parsed.EffectiveRequestedSkin == OverlaySkin.Verdict,
                $"Verdict request is retained and drawn according to build and ownership ({owned}, {built})");
        }

        var old = parsed with { Skin = OverlaySkin.Verdict };
        var oldDrawing = OverlaySkinCatalog.ResolveForDrawing(old, grants).Settings;
        RequireAppearance(OverlaySkinCatalog.VisorAppearanceOf(oldDrawing) == OverlayVisorAppearance.Default,
            "a legacy Verdict row draws the visor until migrated to a visor request");


        using var surface = new AppearanceSurface();
        var fixture = AppearanceFixture() with { ShowEvents = true, ShowChat = true, ShowNotice = true };
        var verdict = VerdictAppearance(fixture);
        var hasCommercial = OverlayVisorDraw.DescribeModule(AlternateAppearance(fixture), "team", AppearanceTime) is not null;
        if (!hasCommercial)
        {
            RequireAppearance(new[] { "team", "events", "chat", "top" }.All(id =>
                OverlayVisorDraw.DescribeModule(verdict, id, AppearanceTime) is null),
                "open core keeps all default module paths");
            RequireAppearance(VerdictPixels(surface, fixture).AsSpan().SequenceEqual(VerdictPixels(surface, verdict)),
                "open core draws Alternate2 pixel-for-pixel as the default visor");
            return;
        }

        var team = OverlayVisorDraw.DescribeModule(verdict, "team", AppearanceTime);
        RequireAppearance(team is { Code: "20:47", ShowPageFooter: false } && team.RefreshAt == AppearanceTime.AddSeconds(31),
            "members describe the time and its next minute and omit the default page footer");
        foreach (var (name, scene) in VerdictStillScenes())
        {
            var input = VerdictAppearance(scene);
            var chrome = OverlayVisorDraw.DescribeModule(input, "team", AppearanceTime)!;
            if (name.StartsWith("pages-", StringComparison.Ordinal))
                RequireAppearance(chrome.PageSquares == (scene.PageCount is 2 or 3 ? scene.PageCount : 0)
                    && (chrome.PageSquares == 0 || chrome.ActiveSquare == scene.PageIndex)
                    && chrome.PageText == (scene.PageCount == 12 ? "4/12 页" : ""),
                    $"{name} describes the expected page indicator");
            var pixels = VerdictPixels(surface, input);
            RequireAppearance(pixels.Any(value => value != 0) && !pixels.AsSpan().SequenceEqual(VerdictPixels(surface, scene)),
                $"{name} settles on visible verdict pixels that differ from the default visor");
        }

        CheckVerdictDetails(surface, verdict);
        CheckVerdictFooterLayout(surface, fixture);
        CheckAppearanceIdle(surface, verdict);
        CheckVerdictBannerCache(surface, verdict with { ShowTeam = false, ShowEvents = false, ShowChat = false, ModuleMotion = true });
    }

    private static void CheckAppearanceTable()
    {
        const string fixture = "contracts/overlay-visor-appearance-table.json";
        DirectoryInfo? root = new(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, fixture)))
            root = root.Parent;
        RequireAppearance(root is not null, "appearance table fixture is available");
        var expected = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(Path.Combine(root!.FullName, fixture)));
        var actual = System.Text.Json.JsonSerializer.SerializeToNode(OverlaySkinCatalog.AppearanceTable.Select(entry => new
        {
            id = entry.Id, itemId = entry.ItemId, entitlement = entry.Entitlement,
            savedSkin = entry.SavedSkin.ToString(), renderKind = entry.RenderKind.ToString(),
            cardImage = entry.CardImage, hoverAnimation = entry.HoverAnimation, noticeKey = entry.NoticeKey,
            hasAppearanceSettings = entry.HasAppearanceSettings, locksTheme = entry.LocksTheme, mediaOptional = entry.MediaOptional,
        }));
        RequireAppearance(System.Text.Json.Nodes.JsonNode.DeepEquals(expected, actual),
            "C# appearance table matches the shared Flutter contract");
    }

    private static void CheckVerdictDetails(AppearanceSurface surface, OverlayVisorScene verdict)
    {
        var member = verdict.Members[0] with { Name = "Vega", Pinned = false, Ship = "W" + new string('M', 70), State = OverlayVisorMemberState.InGame };
        var scene = verdict with
        {
            ModuleMotion = false, ShowNotice = false, ChatPlate = true, MembersAutoHeight = true,
            MembersWidth = 180, EventsWidth = 180, ChatWidth = 180, ChatAutoWidth = false,
            Members = Enumerable.Repeat(member, OverlayVisorDraw.MaxRows).ToArray(),
            PageIndex = 3, PageCount = 12, PageLabel = "第 4 / 12 页",
            EventsCount = OverlayDisplaySettings.MaxEventNotificationCount,
            ChatCount = OverlayDisplaySettings.MaxChatVisibleCount,
            Chat = Enumerable.Repeat(verdict.Chat[0], OverlayDisplaySettings.MaxChatVisibleCount).ToArray(),
        };

        foreach (var right in new[] { false, true })
        {
            var side = right ? "R" : "L";
            var input = scene with
            {
                Spots = new Dictionary<string, OverlayVisorSpot>
                {
                    ["team"] = OverlayVisorSpot.At($"{side}-mid"),
                    ["events"] = OverlayVisorSpot.At($"{side}-top"),
                    ["chat"] = OverlayVisorSpot.At($"{side}-bottom"),
                },
            };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.Draw(renderer, input, 10);
            surface.Draw(renderer, input, 10.1);
            var edge = right ? 180f : 0f;
            float Outward(float distance) => edge + (right ? distance : -distance);
            object Layer(string id)
            {
                var layer = AppearanceLayer(renderer, id);
                RequireAppearance(Get(layer, "Right") is bool aligned && aligned == right, $"{side} {id} uses the requested anchor");
                return layer;
            }
            bool HasMark(AppearanceLayerPixels pixels, float from, float to, float y0, float y1)
            {
                var x0 = Outward(from);
                var x1 = Outward(to);
                return pixels.Area(MathF.Min(x0, x1), y0, MathF.Max(x0, x1), y1)
                    .Any(point => pixels.Alpha(point.X, point.Y) > 32);
            }

            var team = Layer("team");
            var teamShapes = new AppearanceLayerPixels(surface, team, "Shapes");
            var waistCenter = ((float)Get(team, "ContentH")! + 9) / 2;
            RequireAppearance(HasMark(teamShapes, 27, 29, waistCenter + 8, waistCenter + 18),
                $"{side} member second rail steps outward at the waist");
            var nameX0 = right ? 100 : 14;
            var nameX1 = right ? 166 : 80;
            RequireAppearance(HasVerdictTextShadow(surface, team, "Text", "TextCombined", nameX0, 48, nameX1, 73),
                $"{side} member name keeps the dark text edge");
            var ship = ((OverlayVisorDraw.ScrollField[])Get(team, "Scrolls")!).First(field => field.Row == 0 && field.Order == 1);
            RequireAppearance(HasVerdictTextShadow(surface, team, "Marquee", "MarqueeCombined", ship.X, ship.Y - 3, ship.X + ship.W, ship.Y + 23),
                $"{side} overflowing member text keeps the dark text edge");

            var events = Layer("events");
            var eventShapes = new AppearanceLayerPixels(surface, events, "Shapes");
            RequireAppearance(HasMark(eventShapes, 17, 18, 48, 63),
                $"{side} the latest event plate extends outside the spine on its own row");
            for (var row = 1; row < input.Events.Count; row++)
            {
                var y = 22 + row * 70;
                RequireAppearance(HasMark(eventShapes, 15.3f, 16.7f, y + 16, y + 39)
                    && !HasMark(eventShapes, 15.3f, 16.7f, y + 56, y + 65),
                    $"{side} event clip {row + 1} is inside its row with a gap below");
            }

            var chat = Layer("chat");
            var chatHeight = (float)Get(chat, "ContentH")!;
            var countX0 = MathF.Min(Outward(42), Outward(17));
            var countX1 = MathF.Max(Outward(42), Outward(17));
            CheckVerdictReadout(surface, events, right, countX0, 23, countX1, 46, true,
                (FormattableString.Invariant($"{input.Events.Count:00}"), -9, 26, 11, true));
            CheckVerdictReadout(surface, chat, right, countX0, chatHeight - 28, countX1, chatHeight - 5, true,
                (FormattableString.Invariant($"{input.Chat.Count:00}"), -9, chatHeight - 25, 11, true));
            using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
            var timeWidth = painter.Measure("20:47", true, FontWeight.SemiBold, 11);
            CheckVerdictReadout(surface, team, right, right ? 60 : -28, -42, right ? 208 : 120, -15, false,
                ("20:47", 1, -38, 11, true), ("4/12 页", 18 + timeWidth, -37, 10.5f, false));
        }
    }

    private static bool HasVerdictTextShadow(AppearanceSurface surface, object layer, string plain, string withEffects,
        float x0, float y0, float x1, float y1)
    {
        var text = new AppearanceLayerPixels(surface, layer, plain);
        var combined = new AppearanceLayerPixels(surface, layer, withEffects);
        return text.Area(x0, y0, x1, y1).Any(point => text.Alpha(point.X, point.Y) == 0
            && combined.Alpha(point.X, point.Y) >= 3 && (combined.Pixel(point.X, point.Y) & 0xffffff) == 0);
    }

    private static void CheckVerdictReadout(AppearanceSurface surface, object layer, bool right,
        float x0, float y0, float x1, float y1, bool count, params (string Text, float U, float Y, float Size, bool Numeric)[] runs)
    {
        var raw = new AppearanceLayerPixels(surface, layer, "Text");
        var combined = new AppearanceLayerPixels(surface, layer, "TextCombined");
        var transform = (Matrix3x2)Get(layer, "ScrollTransform")!;
        var size = ((ID2D1Bitmap1)Get(layer, "TextCombined")!).PixelSize;
        var width = (float)Get(layer, "ContentWidth")!;
        var dc = surface.Context;
        const int margin = 16;
        using var bitmap = dc.CreateBitmap(new SizeI(size.Width + 2 * margin, size.Height + 2 * margin), IntPtr.Zero, 0,
            new BitmapProperties1(surface.Bitmap.PixelFormat, 96, 96, BitmapOptions.Target));
        using var painter = new OverlayVisorPainter(dc, surface.WriteFactory);
        // Expand the reference on all sides so it retains glyph pixels even if the module target clips them.
        var referenceTransform = transform * Matrix3x2.CreateTranslation(margin, margin);
        dc.Target = bitmap;
        dc.BeginDraw();
        dc.Clear(new Color4(0, 0, 0, 0));
        dc.Transform = referenceTransform;
        foreach (var (text, u, y, fontSize, numeric) in runs)
        {
            var weight = numeric ? FontWeight.SemiBold : FontWeight.Medium;
            var x = right ? width + 13 - u : u - 13;
            if (right != count) x -= painter.Measure(text, numeric, weight, fontSize);
            var ink = numeric ? OverlayVisorStyle.Rgb(229, 234, 238) : OverlayVisorStyle.Rgb(137, 151, 162);
            painter.Text(text, x, y, numeric, weight, fontSize, ink, 0.95f);
        }
        dc.Transform = Matrix3x2.Identity;
        dc.EndDraw().CheckError();
        dc.Target = null;

        var reference = new AppearanceLayerPixels(surface, bitmap, referenceTransform);
        var area = combined.Area(x0, y0, x1, y1).ToArray();
        RequireAppearance(area.Count(point => reference.Alpha(point.X + margin, point.Y + margin) > 64) > 10
            && area.All(point => raw.PixelOrTransparent(point.X, point.Y) == 0
                && PixelsMatch(reference.Pixel(point.X + margin, point.Y + margin), combined.PixelOrTransparent(point.X, point.Y))),
            $"{(right ? "right" : "left")} readout {string.Join(" ", runs.Select(run => run.Text))} retains complete glyphs without a dark edge");
    }

    private static bool PixelsMatch(uint expected, uint actual)
    {
        // An integer translation can still round a text-antialiasing channel by one or two levels.
        for (var shift = 0; shift < 32; shift += 8)
            if (Math.Abs((int)((expected >> shift) & 255) - (int)((actual >> shift) & 255)) > 2) return false;
        return true;
    }

    private static void CheckVerdictFooterLayout(AppearanceSurface surface, OverlayVisorScene fixture)
    {
        var single = fixture with
        {
            Members = Enumerable.Repeat(fixture.Members[0], 8).ToArray(),
            MembersHeight = 414, PageIndex = 0, PageCount = 1, PageLabel = "", ModuleMotion = false,
        };
        var paged = single with { PageIndex = 1, PageCount = 3, PageLabel = "第 2 / 3 页" };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        object DrawTeam(OverlayVisorScene scene, double now)
        {
            surface.Draw(renderer, scene, now);
            return AppearanceLayer(renderer, "team");
        }
        foreach (var auto in new[] { true, false })
        {
            var one = DrawTeam(VerdictAppearance(single with { MembersAutoHeight = auto }), 10);
            var height = (float)Get(one, "ContentH")!;
            var text = new AppearanceLayerPixels(surface, one, "Text");
            var many = DrawTeam(VerdictAppearance(paged with { MembersAutoHeight = auto }), 11);
            RequireAppearance((float)Get(many, "ContentH")! == height
                && text.Raw.AsSpan().SequenceEqual(new AppearanceLayerPixels(surface, many, "Text").Raw),
                $"verdict pagination keeps the member height and row positions with auto height {auto}");
        }
        foreach (var appearance in new[] { single.Style.Appearance, OverlayVisorAppearance.Alternate })
        {
            var one = DrawTeam(single with { MembersAutoHeight = true, Style = single.Style with { Appearance = appearance } }, 12);
            var height = (float)Get(one, "ContentH")!;
            var many = DrawTeam(paged with { MembersAutoHeight = true, Style = paged.Style with { Appearance = appearance } }, 13);
            RequireAppearance((float)Get(many, "ContentH")! == height + OverlayVisorDraw.PageLine,
                $"{appearance} retains its original member footer space");
        }
    }

    private static byte[] VerdictPixels(AppearanceSurface surface, OverlayVisorScene scene)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.DrawSettled(renderer, scene);
        return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
    }

    private static void CheckVerdictBannerCache(AppearanceSurface surface, OverlayVisorScene banner)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, banner, 10);
        var redraws = renderer.Redraws;
        RequireAppearance(renderer.Animating(10.1), "rally uses the default notice fade timing");
        surface.Draw(renderer, banner, 10.2);
        surface.Draw(renderer, banner, 11);
        RequireAppearance(renderer.Redraws == redraws && !renderer.Animating(11), "rally fade composes a cached static band and settles");
    }
}
