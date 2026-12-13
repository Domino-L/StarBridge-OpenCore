using System;
using System.Collections.Immutable;
using System.Threading;
using System.Threading.Tasks;
using Windows.Graphics.Imaging;
using Windows.Media.Control;

namespace StarBridge.OverlayRuntime.Windows.Music;

public sealed record OverlayMediaState(
    string SourceAppUserModelId,
    string Title,
    string Artist,
    OverlayMusicCover? Cover,
    TimeSpan Position,
    TimeSpan Duration,
    DateTimeOffset TimelineUpdatedAt,
    bool IsPlaying,
    double PlaybackRate = 1)
{
    internal long SessionRevision { get; init; }
}

public interface IOverlayMediaSource
{
    ValueTask<OverlayMediaState?> ReadAsync(CancellationToken cancellationToken);
}

public sealed class OverlayMediaSession : IOverlayMediaSource
{
    private static readonly TimeSpan MetadataTimeout = TimeSpan.FromSeconds(2);
    private GlobalSystemMediaTransportControlsSessionManager? manager;
    private GlobalSystemMediaTransportControlsSession? metadataSession;
    private CancellationToken metadataLifetime;
    private Task<MediaDetails?>? metadataRead;
    private MediaDetails? lastDetails;
    private OverlayMusicCover? lastCover;
    private long coverRevision;
    private long sessionRevision;

    public async ValueTask<OverlayMediaState?> ReadAsync(CancellationToken cancellationToken)
    {
        try
        {
            manager ??= await GlobalSystemMediaTransportControlsSessionManager.RequestAsync()
                .AsTask(cancellationToken).ConfigureAwait(false);
            var session = manager.GetCurrentSession();
            if (session is null)
            {
                ResetMetadata();
                return null;
            }

            var playback = session.GetPlaybackInfo();
            var timeline = session.GetTimelineProperties();
            var timelineStart = timeline is { StartTime: var start } ? start : TimeSpan.Zero;
            RefreshMetadata(session, cancellationToken);
            return new OverlayMediaState(
                session.SourceAppUserModelId,
                lastDetails?.Title ?? string.Empty,
                lastDetails?.Artist ?? string.Empty,
                lastCover,
                timeline.Position - timelineStart,
                timeline.EndTime - timelineStart,
                timeline.LastUpdatedTime,
                playback.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing,
                playback.PlaybackRate ?? 1) { SessionRevision = sessionRevision };
        }
        catch (Exception) when (!cancellationToken.IsCancellationRequested)
        {
            // SMTC may be unavailable or the active session may disappear during the read.
            manager = null;
            ResetMetadata();
            return null;
        }
    }

    private void RefreshMetadata(GlobalSystemMediaTransportControlsSession session, CancellationToken token)
    {
        if (!Equals(session, metadataSession) || token != metadataLifetime)
        {
            if (!Equals(session, metadataSession))
                sessionRevision++;
            ResetMetadata();
            metadataSession = session;
            metadataLifetime = token;
        }

        if (metadataRead is { IsCompleted: true } completed)
        {
            if (completed.IsCompletedSuccessfully && completed.Result is { } details)
            {
                lastDetails = details;
                if (details.Bgra is not { } bgra)
                    lastCover = null;
                else if (lastCover is null || !lastCover.Bgra.AsSpan().SequenceEqual(bgra))
                    lastCover = new OverlayMusicCover(++coverRevision, ImmutableArray.CreateRange(bgra));
            }
            metadataRead = null;
        }

        // Keep even the synchronous part of the WinRT metadata request off the playback polling path.
        metadataRead ??= Task.Run(() => ReadDetailsAsync(session, token));
    }

    private void ResetMetadata()
    {
        metadataSession = null;
        metadataRead = null;
        lastDetails = null;
        lastCover = null;
    }

    private static async Task<MediaDetails?> ReadDetailsAsync(
        GlobalSystemMediaTransportControlsSession session, CancellationToken cancellationToken)
    {
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeout.CancelAfter(MetadataTimeout);
            var metadata = await session.TryGetMediaPropertiesAsync().AsTask(timeout.Token)
                .WaitAsync(timeout.Token).ConfigureAwait(false);
            if (metadata is null)
                return null;
            string title = metadata.Title;
            string artist = metadata.Artist;
            timeout.CancelAfter(MetadataTimeout);
            byte[]? bgra = null;
            try
            {
                bgra = await ReadCoverAsync(metadata, timeout.Token).WaitAsync(timeout.Token).ConfigureAwait(false);
            }
            catch (Exception)
            {
                // Artwork is optional, including when the thumbnail provider times out.
            }
            return new MediaDetails(title, artist, bgra);
        }
        catch (Exception)
        {
            // Metadata may time out or its session may disappear independently of playback.
            return null;
        }
    }

    private static async Task<byte[]?> ReadCoverAsync(
        GlobalSystemMediaTransportControlsSessionMediaProperties? metadata, CancellationToken cancellationToken)
    {
        if (metadata?.Thumbnail is not { } thumbnail)
            return null;
        using var stream = await thumbnail.OpenReadAsync().AsTask(cancellationToken).ConfigureAwait(false);
        var decoder = await BitmapDecoder.CreateAsync(stream).AsTask(cancellationToken).ConfigureAwait(false);
        var transform = new BitmapTransform
        {
            ScaledWidth = OverlayMusicCover.Size,
            ScaledHeight = OverlayMusicCover.Size,
            InterpolationMode = BitmapInterpolationMode.Fant,
        };
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied,
            transform, ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb)
            .AsTask(cancellationToken).ConfigureAwait(false);
        return pixels.DetachPixelData();
    }

    private sealed record MediaDetails(string Title, string Artist, byte[]? Bgra);
}
