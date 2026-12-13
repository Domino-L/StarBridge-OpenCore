#if STARBRIDGE_COMMERCIAL_APPEARANCES
using System.IO;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private static OverlayVisorScene VerdictBandScene(OverlayVisorScene scene) =>
        VerdictAppearance(AppearanceBandScene(scene)) with
        {
            NoticeIsRally = true, ModuleMotion = true,
            OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
        };

    private static void CheckVerdictBandMotion(AppearanceSurface surface, OverlayVisorScene fixture)
    {
        var band = VerdictBandScene(fixture);
        var off = band with { ShowNotice = false, NoticeIsRally = false };
        const double showAt = 2, hideAt = 4;
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = "top", Clock = new AppearanceClock() };
        using var still = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = "top", Clock = new AppearanceClock() };
        var quiet = band with { ModuleMotion = false };
        var quietFirst = AppearanceFrame(surface, still, quiet, showAt);

        // First render can already contain the rally (as it does in the standalone window).
        surface.Draw(renderer, band, showAt);
        RequireAppearance(renderer.GroupMotionBusy, "裁决 band: a rally on the first frame starts its own appear");
        var position = renderer.Positions["top"];
        var area = AppearanceBandArea(renderer, band, position);
        var screenScale = AppearanceHeight / 1080f;
        var groupScale = OverlayVisorRenderer.Compact * band.Style.SizeFactor * screenScale;
        var center = (int)MathF.Round(position.X * screenScale + OverlayVisorDraw.TopWidth / 2 * groupScale);
        var tip = (int)MathF.Round(position.X * screenScale + (OverlayVisorDraw.TopWidth / 2 + 344) * groupScale);
        var middle = (int)MathF.Round(position.Y * screenScale + 102 * groupScale);
        var empty = AppearanceFrame(surface, still, off with { ModuleMotion = false }, showAt + 0.01);
        var quietDisappearanceIsTransparent = true;
        for (var y = area.Y0; y < area.Y1 && quietDisappearanceIsTransparent; y++)
            for (var x = area.X0; x < area.X1 && quietDisappearanceIsTransparent; x++)
                quietDisappearanceIsTransparent = empty[(y * AppearanceWidth + x) * 4 + 3] == 0;
        RequireAppearance(!still.GroupMotionBusy && quietDisappearanceIsTransparent && !AppearanceAreaSame(quietFirst, empty, area),
            "裁决 band: with motion disabled it appears and disappears immediately");

        bool RedNear(byte[] pixels, int x, int y, int radius)
        {
            for (var row = y - radius; row <= y + radius; row++)
                for (var col = x - radius; col <= x + radius; col++)
                {
                    var offset = (row * AppearanceWidth + col) * 4;
                    if (pixels[offset + 2] > 30 && pixels[offset + 2] > 2 * pixels[offset + 1]) return true;
                }
            return false;
        }

        var flash = AppearanceFrame(surface, renderer, band, showAt + 0.03);
        RequireAppearance(RedNear(flash, tip, middle, 4), "裁决 band: the 45-degree tip flashes at 0.03 s");
        var line = AppearanceFrame(surface, renderer, band, showAt + 0.08);
        RequireAppearance(RedNear(line, center, middle, 3)
            && AppearanceAreaSame(line, empty, (area.X0, area.Y0, area.X1, middle - 3))
            && AppearanceAreaSame(line, empty, (area.X0, middle + 4, area.X1, area.Y1)),
            "裁决 band: the center seam appears before the plate at 0.08 s");
        var settled = AppearanceFrame(surface, renderer, band, showAt + 0.31);
        RequireAppearance(!renderer.GroupMotionBusy && AppearanceAreaSame(settled, quietFirst, area),
            "裁决 band: the settled frame matches the motion-disabled VerdictDrawBanner");

        surface.Draw(renderer, off, hideAt);
        var folding = AppearanceFrame(surface, renderer, off, hideAt + 0.10);
        int Height(byte[] pixels)
        {
            var rows = 0;
            for (var y = area.Y0; y < area.Y1; y++)
                if (!AppearanceAreaSame(pixels, empty, (area.X0, y, area.X1, y + 1))) rows++;
            return rows;
        }
        var foldedHeight = Height(folding);
        var settledHeight = Height(settled);
        RequireAppearance(renderer.GroupMotionBusy && foldedHeight > 0 && foldedHeight < settledHeight * 0.9,
            $"裁决 band: the plate folds at 0.10 s ({foldedHeight}/{settledHeight} rows)");
        var gone = AppearanceFrame(surface, renderer, off, hideAt + 0.32);
        RequireAppearance(!renderer.GroupMotionBusy && AppearanceAreaSame(gone, empty, area),
            "裁决 band: after 0.32 s its region is clear");

        // In an already open overlay, the slot can also go from empty or an ordinary announcement to a rally.
        var notice = band with { NoticeIsRally = false, NoticeTitle = "舰队公告", NoticeTimer = "", NoticeHint = "" };
        surface.Draw(renderer, notice, 6);
        RequireAppearance(!renderer.GroupMotionBusy, "裁决 band: the ordinary announcement keeps its existing motion");
        surface.Draw(renderer, band, 7);
        RequireAppearance(renderer.GroupMotionBusy, "裁决 band: a rally taking the notice slot starts its own appear");
        surface.Draw(renderer, off, 8);

        using var open = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = "top", Clock = new AppearanceClock() };
        surface.Draw(open, off, 1);
        surface.Draw(open, band, showAt);
        RequireAppearance(open.GroupMotionBusy, "裁决 band: a rally appearing in the open overlay starts its own appear");

        // Disable the announcement's persistent background to isolate its fade from the outgoing band.
        notice = notice with { ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>
        {
            ["top"] = OverlayVisorModuleOpacity.Full with { Background = 0 },
        } };
        // The new announcement starts fading in on the same frame as the old rally starts folding out.
        using var announcementOnly = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = "top", Clock = new AppearanceClock() };
        var openSettled = AppearanceFrame(surface, open, band, hideAt - 0.01);
        var replaced = AppearanceFrame(surface, open, notice, hideAt);
        var announcementStart = AppearanceFrame(surface, announcementOnly, notice, hideAt);
        RequireAppearance(open.GroupMotionBusy && AppearanceAreaSame(replaced, openSettled, area)
            && AppearanceAreaSame(announcementStart, empty, area),
            "裁决 band: an announcement taking the slot starts with the full outgoing rally");
        var replacedFolding = AppearanceFrame(surface, open, notice, hideAt + 0.10);
        var announcementFading = AppearanceFrame(surface, announcementOnly, notice, hideAt + 0.10);
        RequireAppearance(open.GroupMotionBusy && !AppearanceAreaSame(replacedFolding, announcementFading, area)
            && !AppearanceAreaSame(announcementFading, empty, area),
            "裁决 band: the old rally folds while the ordinary announcement fades in");
        var replacedDone = AppearanceFrame(surface, open, notice, hideAt + 0.30);
        var announcementAtHandoff = AppearanceFrame(surface, announcementOnly, notice, hideAt + 0.30);
        RequireAppearance(!open.GroupMotionBusy && AppearanceAreaSame(replacedDone, announcementAtHandoff, area),
            "裁决 band: at 0.30 s only the original announcement fade remains");

        // Isolate the plate so the comparison includes both the premultiplied color and alpha.
        var plate = band with { ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>
        {
            ["top"] = OverlayVisorModuleOpacity.Full with { Background = 0.73f, Decoration = 0, Text = 0 },
        } };
        using var plateRenderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = "top", Clock = new AppearanceClock() };
        surface.Draw(plateRenderer, plate, showAt);
        var beforeSettle = AppearanceFrame(surface, plateRenderer, plate, showAt + 0.2999);
        var afterSettle = AppearanceFrame(surface, plateRenderer, plate, showAt + 0.30);
        var startExit = AppearanceFrame(surface, plateRenderer, plate with { ShowNotice = false, NoticeIsRally = false }, hideAt);
        RequireAppearance(!AppearanceAreaSame(afterSettle, empty, area)
            && AppearanceAreaSame(beforeSettle, afterSettle, area) && AppearanceAreaSame(afterSettle, startExit, area),
            "裁决 band: the fully unfolded animated plate and the static plate match at both handoffs");
    }

    internal static void VerdictBandPictures(string output)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        var band = VerdictBandScene(AppearanceFixture());
        var off = band with { ShowNotice = false, NoticeIsRally = false };
        foreach (var (name, before, after) in new[] { ("appear", off, band), ("disappear", band, off) })
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = "top", Clock = new AppearanceClock() };
            surface.Draw(renderer, before, 1);
            surface.Draw(renderer, before, 1.5);
            foreach (var ms in new[] { 0, 40, 80, 120, 160, 200, 240, 270, 300 })
            {
                surface.Draw(renderer, after, 2 + ms / 1000d);
                Save(surface.Context, surface.Bitmap, null, AppearanceWidth, AppearanceHeight,
                    Path.Combine(output, $"verdict-band-{name}-{ms:D3}ms.png"));
            }
        }
    }
}
#endif
