using System.Threading;
using System.Windows.Threading;

namespace StarBridge.Desktop;

/// <summary>
/// The visor's music (0.7.4 夜幕之声): the music source runs only while an appearance that draws music is shown, and a new
/// reading asks for an overlay frame at most 30 times a second. A pause, media loss, or paused track change settles in one frame.
/// </summary>
internal sealed partial class OverlayCompositionHudWindow
{
    /// <summary>Set by the Windows runtime when it creates the window; null (no music) everywhere else.</summary>
    internal IOverlayVisorMusicSource? VisorMusicSource { get; set; }
    private readonly object _visorMusicGate = new();
    private long _visorMusicGeneration;
    private long _visorMusicRenderGeneration;
    private bool _visorMusicClosing;
    private bool _visorMusicRunning;
    private IOverlayVisorMusicSource? _visorMusicSubscribed;
    private EventHandler? _visorMusicChanged;
    private readonly OverlayVisorMusicPacer _visorMusicPacer = new();
    private DispatcherTimer? _visorMusicTimer;

    /// <summary>An appearance that draws music (夜幕之声), shown, not hiding or closing.</summary>
    internal static bool VisorMusicWanted(OverlayVisorAppearance appearance, bool visible, bool hiding, bool closing, bool temporarilyHidden) =>
        appearance == OverlayVisorAppearance.Alternate3 && visible && !hiding && !closing && !temporarilyHidden;

    /// <summary>Render thread: starts or stops the source for this frame and returns the reading to draw (null: none).</summary>
    private OverlayVisorMusic? TakeVisorMusic(bool wanted)
    {
        lock (_visorMusicGate)
        {
            // A frame may have begun before the owner thread hid or changed the window.
            if (!wanted || !_isVisible || _disposed || _renderThreadDisposed || _visorMusicClosing ||
                SettingsVisorAppearance != OverlayVisorAppearance.Alternate3 || VisorMusicSource is not { } source)
            {
                StopVisorMusic();
                return null;
            }
            if (_visorMusicRenderGeneration != _visorMusicGeneration)
                StopVisorMusic();
            source.Configure(_settings.AppearanceOptions.Nightfall.Music);
            if (!_visorMusicRunning)
            {
                var generation = _visorMusicRenderGeneration = ++_visorMusicGeneration;
                _visorMusicRunning = true;
                _visorMusicSubscribed = source;
                _visorMusicChanged = (_, _) => OnVisorMusicChanged(generation);
                source.Changed += _visorMusicChanged;
                try { source.Start(); }
                catch (Exception error)
                {
                    DesktopRuntimeDiagnostics.WriteDiagnosticLog($"visor music start failed: {error.GetType().Name}");
                    StopVisorMusic();
                    return null;
                }
            }
            var music = source.Current;
            _visorMusicPacer.Drawn(music, VisorNow);
            OverlayVisorMusicLatest.Value = music;
            return music;
        }
    }

    /// <summary>Invalidates capture on the calling thread and leaves render state on its own dispatcher.</summary>
    private void InvalidateVisorMusic(bool closing = false)
    {
        if (VisorMusicSource is not { } source) return;
        lock (_visorMusicGate)
        {
            if (_visorMusicClosing) return;
            _visorMusicClosing = closing;
            Interlocked.Increment(ref _visorMusicGeneration);
            StopVisorMusicSource(source);
        }
        if (_renderDispatcher is { HasShutdownStarted: false, HasShutdownFinished: false } dispatcher)
            dispatcher.BeginInvoke(DispatcherPriority.Send, new Action(() =>
            {
                lock (_visorMusicGate)
                {
                    if (_visorMusicRenderGeneration != _visorMusicGeneration)
                        StopVisorMusic();
                }
            }));
    }

    private static void StopVisorMusicSource(IOverlayVisorMusicSource source)
    {
        try { source.Stop(); }
        catch (Exception error) { DesktopRuntimeDiagnostics.WriteDiagnosticLog($"visor music stop failed: {error.GetType().Name}"); }
    }

    /// <summary>Render thread (or teardown): forgets any queued frame and stops capture if still active.</summary>
    private void StopVisorMusic()
    {
        OverlayVisorMusicLatest.Value = null;
        lock (_visorMusicGate)
        {
            _visorMusicTimer?.Stop();
            _visorMusicTimer = null;
            _visorMusicPacer.Reset();
            if (!_visorMusicRunning) return;
            _visorMusicRunning = false;
            if (_visorMusicSubscribed is { } source)
            {
                source.Changed -= _visorMusicChanged;
                _visorMusicSubscribed = null;
                _visorMusicChanged = null;
                if (_visorMusicRenderGeneration == _visorMusicGeneration)
                {
                    Interlocked.Increment(ref _visorMusicGeneration);
                    StopVisorMusicSource(source);
                }
            }
        }
    }

    /// <summary>The source's thread: hand the reading to the render thread, which decides whether it is worth a frame.</summary>
    private void OnVisorMusicChanged(long generation)
    {
        var dispatcher = _renderDispatcher;
        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished) return;
        dispatcher.BeginInvoke(DispatcherPriority.Render, new Action(() => RequestVisorMusicFrameFor(generation)));
    }

    private void RequestVisorMusicFrameFor(long generation)
    {
        if (generation == Volatile.Read(ref _visorMusicGeneration))
            RequestVisorMusicFrame();
    }

    private void RequestVisorMusicFrame()
    {
        if (!_visorMusicRunning || _visorMusicRenderGeneration != Volatile.Read(ref _visorMusicGeneration) ||
            _disposed || _renderThreadDisposed || VisorMusicSource is not { } source) return;
        var delay = _visorMusicPacer.Next(source.Current, VisorNow);
        if (delay is null) return;
        if (delay.Value <= TimeSpan.Zero)
        {
            _visorMusicTimer?.Stop();
            DrawVisorMusicFrame();
            return;
        }
        if (_visorMusicTimer is { IsEnabled: true }) return;
        if (_visorMusicTimer is null)
        {
            if (_renderDispatcher is not { } dispatcher) return;
            var generation = _visorMusicRenderGeneration;
            var timer = _visorMusicTimer = new DispatcherTimer(DispatcherPriority.Render, dispatcher);
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                RequestVisorMusicFrameFor(generation);
            };
        }
        _visorMusicTimer.Interval = delay.Value;
        _visorMusicTimer.Start();
    }

    private void DrawVisorMusicFrame()
    {
        if (_isVisible && !_disposed && !_renderThreadDisposed && !_visorClosing && _state is { VisorStyle: true })
            DrawFrame();
    }
}

/// <summary>
/// When a music reading is worth a frame: only a reading not drawn yet, while playing (and once more when it stops, so the
/// still look is drawn, or when the song changes while still), and no sooner than 1/30 s after the last music frame.
/// </summary>
internal sealed class OverlayVisorMusicPacer
{
    /// <summary>The most music frames a second.</summary>
    public const int FrameCap = 30;
    private const double Interval = 1.0 / FrameCap;
    private long _drawnVersion = -1;
    private bool _drawnPlaying;
    private (string? Title, string? Artist, long Cover, TimeSpan Position, TimeSpan Duration) _drawnStill;
    private double _drawnAt = double.NegativeInfinity;

    public void Drawn(OverlayVisorMusic? music, double now)
    {
        _drawnVersion = music?.Version ?? -1;
        _drawnPlaying = music?.Playing == true;
        _drawnStill = Still(music);
        _drawnAt = now;
    }

    public void Reset()
    {
        _drawnVersion = -1;
        _drawnPlaying = false;
        _drawnStill = default;
        _drawnAt = double.NegativeInfinity;
    }

    private static (string?, string?, long, TimeSpan, TimeSpan) Still(OverlayVisorMusic? music) =>
        music is { HasMedia: true }
            ? (music.Title, music.Artist, music.CoverRevision, music.Position, music.Duration)
            : default;

    /// <summary>Null: no frame. Zero: draw now. Otherwise: draw after that long.</summary>
    public TimeSpan? Next(OverlayVisorMusic? music, double now)
    {
        if (music is null || music.Version == _drawnVersion) return null;
        if (!music.Playing && !_drawnPlaying && Still(music) == _drawnStill) return null;
        var wait = _drawnAt + Interval - now;
        return wait <= 0 ? TimeSpan.Zero : TimeSpan.FromSeconds(wait);
    }
}
