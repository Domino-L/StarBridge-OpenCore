namespace StarBridge.Desktop;

/// <summary>Which music-driven parts a group draw covers (12-03 夜幕之声 perf).</summary>
internal enum OverlayVisorMusicPart { All, Static, Dynamic }

internal sealed partial class OverlayVisorDraw
{
    /// <summary>
    /// Which music-driven parts to draw: All as before; Static leaves out the parts that move with every music snapshot;
    /// Dynamic draws only those (see <see cref="DrawDynamicFrame"/>), over the cached static shapes.
    /// </summary>
    internal OverlayVisorMusicPart MusicPart { get; init; }

    partial void DrawAppearanceFrameDynamic(string id, float height, OverlayVisorScene scene, ModuleChrome chrome, ref bool handled);
    partial void DescribeAppearanceMusicKey(string id, ref string? key, ref bool moving);

    /// <summary>The shapes that move with every music snapshot only, over the cached static shapes; false when the look has none.</summary>
    internal bool DrawDynamicFrame(string id, float height, OverlayVisorScene scene)
    {
        var handled = false;
        if (Chrome is { } chrome && !Bare) DrawAppearanceFrameDynamic(id, height, scene, chrome, ref handled);
        return handled;
    }

    /// <summary>
    /// What of the music the static layer shows (quantized), or null when the group has no split: the static layer then redraws
    /// only when this changes. <paramref name="moving"/>: the group also has parts drawn each frame on their own.
    /// </summary>
    internal string? MusicStaticKey(string id, out bool moving)
    {
        string? key = null;
        moving = false;
        if (Chrome is not null && !Bare) DescribeAppearanceMusicKey(id, ref key, ref moving);
        return key;
    }
}
