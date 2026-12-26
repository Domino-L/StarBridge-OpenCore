using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Wallpapers;

public sealed class WallpaperBridge : IBridgeRequestDispatcher
{
    private readonly WallpaperDownloads _downloads;
    private readonly Func<long> _generation;
    private readonly Func<(BridgeAccountContext? Context, long Generation)> _owner;
    private readonly Action<string, string, int> _log;

    internal WallpaperBridge(WallpaperDownloads downloads, Func<long> generation,
        Func<(BridgeAccountContext? Context, long Generation)> owner, Action<string, string, int> log)
    {
        _downloads = downloads;
        _generation = generation;
        _owner = owner;
        _log = log;
        _downloads.ManifestChanged += PublishManifestChanged;
    }

    public static IReadOnlyList<string> Capabilities { get; } =
    [
        "wallpapers.manifest", "wallpapers.imageStatus", "wallpapers.packStatus",
        "wallpapers.downloadImage", "wallpapers.prepareUse", "wallpapers.downloadPack",
        "wallpapers.deletePack", "wallpapers.retry", "wallpapers.readSettings", "wallpapers.saveSettings"
    ];

    public event Action<BridgeEnvelope>? EventReady;

    private void PublishManifestChanged() =>
        EventReady?.Invoke(BridgeEnvelope.Event("wallpapers.manifestChanged", _generation(), 0, new { schemaVersion = 1 }));

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var owner = _owner();
            var accountScoped = (request.Name is "wallpapers.prepareUse" or "wallpapers.downloadPack") &&
                request.AccountContext is not null;
            if (request.MessageType != BridgeMessageTypes.Request ||
                (accountScoped ? (request.AccountContext, request.SessionGeneration) != owner :
                    request.AccountContext is not null || request.SessionGeneration != _generation()))
                return Error(request, "wallpaper.stale_generation");
            if (request.Name == "wallpapers.prepareUse" && !accountScoped)
                return Error(request, "wallpaper.account_required");

            cancellationToken.ThrowIfCancellationRequested();
            var body = request.Payload;
            var expected = request.Name switch
            {
                "wallpapers.imageStatus" or "wallpapers.downloadImage" => new[] { "imageId", "audience" },
                "wallpapers.prepareUse" or "wallpapers.retry" => ["imageId"],
                "wallpapers.packStatus" or "wallpapers.deletePack" => ["packId"],
                "wallpapers.downloadPack" when body.TryGetProperty("imageIds", out _) =>
                    ["packId", "reason", "imageIds"],
                "wallpapers.downloadPack" => ["packId", "reason"],
                "wallpapers.saveSettings" => ["line", "autoDownloadUnlocked"],
                "wallpapers.manifest" or "wallpapers.readSettings" => [],
                _ => throw new ArgumentException("request")
            };
            var fields = body.EnumerateObject().Select(item => item.Name).ToArray();
            if (fields.Length != expected.Length + 1 || fields.Distinct(StringComparer.Ordinal).Count() != fields.Length ||
                fields.Except(expected.Append("schemaVersion"), StringComparer.Ordinal).Any() ||
                body.GetProperty("schemaVersion").GetInt32() != 1)
                return Error(request, "wallpaper.invalid_request");

            string Id(string name)
            {
                var id = body.GetProperty(name).GetString();
                return WallpaperManifest.ValidId(id) ? id! : throw new ArgumentException("id");
            }
            bool Visitor() => body.GetProperty("audience").GetString() switch
            {
                "owner" => false,
                "visitor" => true,
                _ => throw new ArgumentException("audience")
            };

            object? result = null;
            switch (request.Name)
            {
                case "wallpapers.manifest":
                    result = _downloads.Manifest;
                    // A build without download sites says so, so the panel can explain
                    // instead of offering a retry that cannot help. Every other reply,
                    // including a configured build still waiting for its first manifest,
                    // stays exactly as before.
                    if (result is null && !_downloads.RemoteConfigured)
                        return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, remoteConfigured = false }), []);
                    break;
                case "wallpapers.imageStatus":
                    var statusVisitor = Visitor();
                    result = ForAudience(_downloads.Status(Id("imageId"), statusVisitor), statusVisitor);
                    break;
                case "wallpapers.packStatus":
                    result = _downloads.PackStatus(Id("packId"));
                    break;
                case "wallpapers.downloadImage":
                    var visitor = Visitor();
                    result = ForAudience(await _downloads.DownloadAsync(Id("imageId"),
                        visitor ? WallpaperPriority.Visitor : WallpaperPriority.Pack, false, cancellationToken)
                        .ConfigureAwait(false), visitor);
                    break;
                case "wallpapers.prepareUse":
                    result = await _downloads.PrepareAsync(Id("imageId"), cancellationToken).ConfigureAwait(false);
                    if (_owner() != owner) return Error(request, "wallpaper.stale_generation");
                    break;
                case "wallpapers.downloadPack":
                    var newlyUnlocked = body.GetProperty("reason").GetString() switch
                    {
                        "manual" when !body.TryGetProperty("imageIds", out _) => false,
                        "automatic" when body.TryGetProperty("imageIds", out _) => true,
                        "newlyUnlocked" when accountScoped => true,
                        _ => throw new ArgumentException("reason")
                    };
                    var candidates = body.TryGetProperty("imageIds", out var list)
                        ? list.EnumerateArray().Select(item => item.GetString() ?? throw new ArgumentException("imageIds"))
                            .ToHashSet(StringComparer.Ordinal) : null;
                    var skipped = _downloads.DownloadPack(Id("packId"), newlyUnlocked,
                        accountScoped ? request.SessionGeneration : null, candidates);
                    if (skipped.Length != 0) result = new { skipped };
                    break;
                case "wallpapers.deletePack":
                    _downloads.DeletePack(Id("packId"));
                    break;
                case "wallpapers.retry":
                    _downloads.Retry(Id("imageId"));
                    break;
                case "wallpapers.readSettings":
                    result = SettingsReply();
                    break;
                case "wallpapers.saveSettings":
                    _downloads.SetSettings(new(body.GetProperty("line").GetString()!,
                        body.GetProperty("autoDownloadUnlocked").GetBoolean()));
                    result = SettingsReply();
                    break;
            }

            return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, result }), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (InvalidOperationException error) when (error.Message is "wallpaper.in_use" or "wallpaper.pack_unavailable")
        { return Error(request, error.Message); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        { return Error(request, "wallpaper.storage"); }
        catch (Exception error) when (error is JsonException or ArgumentException or InvalidOperationException or
            KeyNotFoundException or FormatException or OverflowException or BridgeProtocolException)
        { return Error(request, "wallpaper.invalid_request"); }
    }

    /// <summary>The saved settings plus the configured lines; older readers ignore "lines".</summary>
    private object SettingsReply()
    {
        var settings = _downloads.Settings;
        return new { line = settings.Line, autoDownloadUnlocked = settings.AutoDownloadUnlocked, lines = _downloads.Lines };
    }

    private static WallpaperStatus ForAudience(WallpaperStatus status, bool visitor)
    {
        if (!visitor) return status;
        return status with { State = status.State == "failed" ? status.LocalPath is null ? "thumbnailOnly" : "local" : status.State,
            Error = null, RequiredMb = null, ReadyForUse = false, Guidance = null };
    }

    internal static bool Observes(string name) => name is "personalProfile.readBackground" or "personalProfile.saveBackground" or
        "personalProfile.getSelf" or "personalProfile.updatePresentation" or "personalProfile.localRead" or "personalProfile.localSave" or
        "users.profile" or "communities.memberPersonalProfile";

    internal void Observe(BridgeEnvelope request, BridgeEnvelope response, CancellationToken token)
    {
        if (token.IsCancellationRequested || response.MessageType != BridgeMessageTypes.Response ||
            _owner() != (request.AccountContext, request.SessionGeneration) || request.AccountContext is null) return;
        var body = response.Payload;
        if (body.ValueKind != JsonValueKind.Object) return;
        var visitor = request.Name is "users.profile" or "communities.memberPersonalProfile";
        if (visitor && (!body.TryGetProperty("editable", out var editable) || editable.ValueKind != JsonValueKind.False)) return;
        if (body.TryGetProperty("profile", out var profile) || body.TryGetProperty("content", out profile)) body = profile;
        if (body.ValueKind != JsonValueKind.Object || !body.TryGetProperty("wallpaperId", out var value) ||
            value.ValueKind != JsonValueKind.String || !WallpaperManifest.ValidId(value.GetString())) return;
        var id = value.GetString()!;
        try
        {
            if (visitor) _downloads.ObserveVisitor(id);
            else _downloads.ObserveCurrent(id);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidOperationException) { _log(id, "observation_failed", 1); }
    }

    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code) =>
        new(BridgeEnvelope.ErrorResponse(request, new(code, "Wallpaper operation unavailable.", true)), []);

    public void Dispose() => _downloads.ManifestChanged -= PublishManifestChanged;
}
