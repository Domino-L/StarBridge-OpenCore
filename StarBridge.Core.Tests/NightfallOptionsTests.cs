using StarBridge.Core.Overlay;

namespace StarBridge.Core.Tests;

internal static class NightfallOptionsTests
{
    internal static void Run()
    {
        var defaults = OverlayAppearanceOptions.Empty.Nightfall;
        Check(defaults == new NightfallVisorOptions() && defaults.Lettering == "夜幕之声", "original defaults");
        Check(NightfallVisorOptions.NormalizeLettering("  ") == defaults.Lettering, "empty custom text");
        Check(NightfallVisorOptions.NormalizeLettering("夜幕之声测试甲") == "夜幕之声测试", "six Chinese characters");
        Check(NightfallVisorOptions.NormalizeLettering("ABCDEFGHIJKLM") == "ABCDEFGHIJKL", "twelve Latin letters");
        Check(NightfallVisorOptions.NormalizeLettering("AB夜幕之声测试") == "AB夜幕之声测", "mixed text budget");
        Check(NightfallVisorOptions.NormalizeLettering("ABCDEFGHIJK𠀀") == "ABCDEFGHIJK", "whole supplementary character");
        var options = OverlayAppearanceOptions.Parse(
            """{"schemaVersion":1,"profiles":{"visor-nightfall-signal":{"version":1,"values":{"lettering":"","hologram":"ignored","lightbox":"7","beatSource":"Kick"}}}}""");
        Check(options.NormalizeNightfall().Nightfall == (defaults with { BeatSource = NightfallBeatSource.Kick }),
            "invalid individual settings use defaults and valid settings remain");
        Console.WriteLine("PASS Nightfall settings defaults and lettering");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
