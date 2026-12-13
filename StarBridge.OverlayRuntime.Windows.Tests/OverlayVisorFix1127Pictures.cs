using System.IO;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    /// <summary>
    /// 11-27 user reports: the members counts line on 夜影 and a short main-fleet chat line, in all three looks.
    /// Usage: --visor-fix-1127-pictures &lt;out&gt;.
    /// </summary>
    internal static void Fix1127Pictures(string output)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        var scene = AppearanceFixture() with { TeamTitle = "星海舰桥", TeamCount = "共 4 人" };
        void Capture(string name, OverlayVisorScene input)
        {
            using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
            {
                surface.DrawSettled(renderer, input);
                Save(surface.Context, surface.Bitmap, null, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"default-{name}.png"));
            }
            SaveAlternateAppearancePicture(surface, input, 1, 1, Path.Combine(output, $"nightshade-{name}.png"));
            using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
            {
                surface.DrawSettled(renderer, VerdictAppearance(input));
                Save(surface.Context, surface.Bitmap, null, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"verdict-{name}.png"));
            }
        }
        Capture("team", scene);
        var chat = scene with { ShowTeam = false, ShowChat = true, ChatAutoWidth = true, ChatTitle = "主舰队聊天" };
        Capture("chat-one", chat with { Chat = [new("多米诺", "1", 1)] });
        Capture("chat-two", chat with { Chat = [new("多米诺", "1", 1), new("多米诺", "1234567", 1)] });
        Capture("chat-unnamed", chat with { Chat = [new("", "1", 1), new("多米诺", "1234567", 1)] });
    }
}
