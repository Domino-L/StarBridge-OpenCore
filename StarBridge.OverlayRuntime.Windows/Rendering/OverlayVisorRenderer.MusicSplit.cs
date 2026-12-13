using System.Numerics;
using Vortice.Direct2D1;
using Vortice.Mathematics;

namespace StarBridge.Desktop;

/// <summary>
/// 12-03 (user: 夜幕之声很卡): a look whose group moves with every music snapshot keeps that group's static shapes in a cache
/// and draws only the moving parts each frame over them (<see cref="OverlayVisorDraw.MusicPart"/>). The text, the haze and
/// the static shapes redraw only when their own signature changes; the shapes' effects are composed again each music frame.
/// </summary>
internal sealed partial class OverlayVisorRenderer
{
    private sealed partial class Layer
    {
        /// <summary>The group's static shapes (MusicPart Static), when its look splits the music; null otherwise.</summary>
        public ID2D1Bitmap1? StaticShapes;
        /// <summary>This layer is drawn split: static shapes cached, moving parts each frame.</summary>
        public bool SplitMusic;
        /// <summary>The music snapshot the moving parts were last drawn for.</summary>
        public string? DynamicKey;
        /// <summary>Makes the draw for the moving parts at a frame (same group geometry as the last full redraw).</summary>
        public Func<OverlayVisorScene, double, OverlayVisorDraw>? DynamicDraw;
        public Matrix3x2 DynamicTransform;
        public float DynamicHeight;
        /// <summary>The shapes' effects as last composed (a custom plate, the decoration opacity).</summary>
        public bool CustomPlate;
        public float Decoration = 1;
    }

    /// <summary>
    /// The music part of a group's signature: for a split group the quantized static key (the moving parts are keyed apart in
    /// <paramref name="dynamicKey"/>); otherwise null and the caller keys the whole snapshot as before.
    /// </summary>
    private string? MusicSplitKey(string id, OverlayVisorScene s, OverlayVisorDraw.ModuleChrome? chrome, bool right, double now,
        out string? dynamicKey)
    {
        dynamicKey = null;
        if (chrome is null || s.Music is not { Playing: true } music || NightfallIntroAt(s, now) < 1) return null;
        var key = new OverlayVisorDraw(_p, OverlayVisorDraw.ModuleStyle(s.Style, chrome), right, now,
            id == "team" ? _teamWidth : OverlayVisorDraw.Width) { Chrome = chrome, Music = s.Music }
            .MusicStaticKey(id, out var moving);
        if (key is null) return null;
        if (moving) dynamicKey = music.Version.ToString(System.Globalization.CultureInfo.InvariantCulture);
        return key;
    }

    /// <summary>The cache for a split layer's static shapes, the size of its shapes.</summary>
    private ID2D1Bitmap1 StaticShapesFor(Layer l)
    {
        var size = l.Shapes.PixelSize;
        if (l.StaticShapes is { } held && held.PixelSize.Width == size.Width && held.PixelSize.Height == size.Height) return held;
        l.StaticShapes?.Dispose();
        return l.StaticShapes = _dc.CreateBitmap(new SizeI(size.Width, size.Height), IntPtr.Zero, 0,
            new BitmapProperties1(_pf, 96, 96, BitmapOptions.Target));
    }

    /// <summary>The shapes = the cached static shapes + this frame's moving parts.</summary>
    private void ComposeSplitShapes(string id, Layer l, OverlayVisorScene s, double now)
    {
        _dc.Target = l.Shapes; _dc.BeginDraw(); _dc.Clear(new Color4(0, 0, 0, 0));
        if (l.StaticShapes is { } cached) _dc.DrawImage(cached);
        if (l.DynamicDraw is { } make)
        {
            var tr = l.DynamicTransform;
            _dc.Transform = tr; _p.Base = tr; _p.Alpha = 1; _p.Pass = OverlayVisorPass.Shapes;
            make(s, now).DrawDynamicFrame(id, l.DynamicHeight, s);
            _p.Pass = OverlayVisorPass.All;
            _dc.Transform = Matrix3x2.Identity; _p.Base = Matrix3x2.Identity;
        }
        _dc.EndDraw().CheckError();
    }

    /// <summary>A music frame of a split group: only the moving parts and the shapes' effects; the text and haze stay.</summary>
    private void RedrawSplitMusic(string id, Layer l, OverlayVisorScene s, double now)
    {
        ComposeSplitShapes(id, l, s, now);
        ComposeShapeEffects(l, l.Chrome, l.CustomPlate, l.Decoration);
        _dc.Target = null;
        MusicFrames++;
    }

    /// <summary>Music frames that redrew only a split group's moving parts (not counted in <see cref="Redraws"/>).</summary>
    public int MusicFrames { get; private set; }

    /// <summary>The layer's shapes with their effects, over the haze (or a look's own plate), into Combined.</summary>
    private void ComposeShapeEffects(Layer l, OverlayVisorDraw.ModuleChrome? chrome, bool customPlate, float decoration)
    {
        _dc.Target = l.Combined; _dc.BeginDraw(); _dc.Clear(new Color4(0, 0, 0, 0));
        if (!customPlate) DrawOutput(l.HazeBlur); else _dc.DrawImage(l.HazeMask);
        WithOpacity(decoration, () =>
        {
            _dc.DrawImage(l.Shapes);
            if (chrome?.Bloom > 0) DrawAppearanceBloom(l, Math.Clamp(chrome.Bloom, 0, 1));
        });
        _dc.EndDraw().CheckError();
    }
}
