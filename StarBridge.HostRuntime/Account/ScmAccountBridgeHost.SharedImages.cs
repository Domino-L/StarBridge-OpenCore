using StarBridge.Core.ShipMedia;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private HangarSharedImageStore? _sharedImages;

    internal void ConfigureSharedImages(HangarSharedImageStore store) => _sharedImages = store;

    /// <summary>
    /// Remembered shared images and this owner's media list, for a publication that uploads nothing. Null when there
    /// is nothing to carry or the list cannot be read now: then the publication simply carries no images.
    /// </summary>
    private async Task<SharedImageContext?> ReadSharedImagesAsync(BridgeAccountContext context, CancellationToken token)
    {
        var remembered = _sharedImages?.Read(context);
        if (remembered is not { Count: > 0 }) return null;
        try
        {
            return await ExecuteHangarMediaAsync(context, async (bearer, owner, current, ct) =>
                new SharedImageContext(remembered, await _hangarMedia!.ReadAsync(bearer, owner, current, ct).ConfigureAwait(false), owner),
                token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (Exception error) when (error is not (OutOfMemoryException or StackOverflowException)) { return null; }
    }

    /// <summary>
    /// After an accepted publication: remember <paramref name="images"/> (the carried images still valid, or exactly
    /// what a save with uploads carried). When the relay refused the carried images and the publication went out
    /// without them, nothing is remembered: the user shares images again with "上传新图片".
    /// </summary>
    private void RememberSharedImages(BridgeAccountContext context, object? result, IReadOnlyDictionary<string, string>? images,
        bool carriedRejected)
    {
        if (_sharedImages is null || result is not Communities.CommunityCommand { Status: "accepted" }) return;
        try
        {
            if (carriedRejected) _sharedImages.Write(context, new Dictionary<string, string>());
            else if (images is not null) _sharedImages.Write(context, images);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { /* Next publication tries again. */ }
    }

    private sealed record SharedImageContext(IReadOnlyDictionary<string, string> Remembered,
        ShipMediaSummaryContract[] Mine, string Owner);
}
