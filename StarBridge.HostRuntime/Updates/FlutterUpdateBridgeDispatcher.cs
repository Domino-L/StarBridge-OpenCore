using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Updates;

public sealed class FlutterUpdateBridgeDispatcher(IApplicationUpdateSource? runtime,
    Func<string?> currentVersion, Func<long> generation,
    FlutterUpdateStartupReporter? startupReporter = null,
    FlutterUpdateInstallation? installation = null,
    Func<long, object, BridgeEnvelope>? progressEvent = null,
    Action? firstFrameReady = null, Lifecycle.DeviceNetworkAdmission? network = null,
    Support.TestBuildNoticeStore? terms = null) : IBridgeRequestDispatcher
{
    // Manual update work uses current terms; automatic work keeps the device gate.
    private readonly Lifecycle.DeviceNetworkAdmission? _manualNetwork = terms is null ? network : new(terms.IsAcknowledged);
    public const string RequestName = "applicationUpdates.check";
    public const string HeroReadRequestName = "applicationUpdates.heroRead";
    public static IReadOnlyList<string> SourceCapabilities(IApplicationUpdateSource? source) =>
        source is FlutterInstallerUpdateSource ? new[] { HeroReadRequestName } : Array.Empty<string>();
    public const string ReadyRequestName = "applicationUpdates.firstFrameReady";
    public const string PrepareRequestName = "applicationUpdates.prepare";
    public const string HandoffRequestName = "applicationUpdates.handoff";
    public const string SilentHandoffRequestName = "applicationUpdates.silentHandoff";
    public const string RevokeSilentRequestName = "applicationUpdates.revokeSilentHandoff";
    public const string ProgressEventName = "applicationUpdates.progress";
    public const string AutoStateRequestName = "applicationUpdates.autoState";
    public const string AutoPreferencesRequestName = "applicationUpdates.setAutoPreferences";
    public const string AutoChangedEventName = "applicationUpdates.autoChanged";
    public static IReadOnlyList<string> AutoCapabilities { get; } =
        [AutoStateRequestName, AutoPreferencesRequestName, AutoChangedEventName, SilentHandoffRequestName, RevokeSilentRequestName];
    public static IReadOnlyList<string> AdvertisedCapabilities { get; } = [RequestName];
    private readonly AutoUpdateScheduler? _autoUpdate;
    private readonly Func<long, object, BridgeEnvelope>? _autoEvent;
    private volatile bool _disposed;
    internal Func<bool>? ReadAutomaticEnabled { get; init; }
    internal SilentUpdateNotices? SilentNotices { get; init; }

    public FlutterUpdateBridgeDispatcher(IApplicationUpdateSource? runtime, Func<string?> currentVersion,
        Func<long> generation, FlutterUpdateStartupReporter? startupReporter, FlutterUpdateInstallation? installation,
        AutoUpdateScheduler? autoUpdate, Func<long, object, BridgeEnvelope>? autoEvent,
        Func<long, object, BridgeEnvelope>? progressEvent = null, Action? firstFrameReady = null,
        Lifecycle.DeviceNetworkAdmission? network = null, Support.TestBuildNoticeStore? terms = null)
        : this(runtime, currentVersion, generation, startupReporter, installation, progressEvent, firstFrameReady, network, terms)
    {
        _autoUpdate = autoUpdate;
        _autoEvent = autoEvent;
        if (_autoUpdate is not null) _autoUpdate.Changed += PublishAutoState;
    }

    public event Action<BridgeEnvelope>? EventReady;
    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        Lifecycle.DeviceNetworkAdmission.Lease? networkWork = null;
        CancellationTokenSource? networkDeadline = null;
        var diagnostics = request.Name == PrepareRequestName ? new FlutterUpdatePreparationDiagnostics() : null;
        BridgeDispatchBatch Reject(string exceptionType = nameof(InvalidOperationException))
        {
            diagnostics?.Rejected(exceptionType);
            return Error(request);
        }
        try
        {
            cancellationToken.ThrowIfCancellationRequested();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (_disposed || request.SessionGeneration != generation()) return Reject();
            if (SilentUpdateNotices.Capabilities.Contains(request.Name))
                return SilentNotices?.Dispatch(request) ?? Reject();
            if (request.Name is SilentHandoffRequestName or RevokeSilentRequestName)
            {
                if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
                    request.Payload.ValueKind != JsonValueKind.Object || request.Payload.EnumerateObject().Count() != 1 ||
                    !request.Payload.TryGetProperty("schemaVersion", out var silentSchema) || !silentSchema.TryGetInt32(out var silentVersion) || silentVersion != 1)
                    return Reject();
                if (request.Name == RevokeSilentRequestName) installation?.RevokeSilentHandoff?.Invoke();
                else if (installation?.SilentHandoffAsync is { } silent) await silent(cancellationToken);
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1 }, preserveRequestAccountContext: false), []);
            }
            if (request.Name is AutoStateRequestName or AutoPreferencesRequestName)
                return DispatchAuto(request);
            var installing = request.Name is PrepareRequestName or HandoffRequestName;
            var hero = request.Name == HeroReadRequestName;
            var hasAutomatic = request.Payload.ValueKind == JsonValueKind.Object &&
                request.Payload.TryGetProperty("automatic", out _);
            var automatic = hasAutomatic && request.Payload.GetProperty("automatic").ValueKind == JsonValueKind.True;
            if (request.Name is not (RequestName or ReadyRequestName or PrepareRequestName or HandoffRequestName or HeroReadRequestName) || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext is not null || request.Payload.ValueKind != JsonValueKind.Object ||
                hasAutomatic && (request.Name is not (RequestName or HeroReadRequestName) ||
                    request.Payload.GetProperty("automatic").ValueKind is not (JsonValueKind.True or JsonValueKind.False)) ||
                request.Payload.EnumerateObject().Count() != (hero ? 3 : installing ? 2 : 1) + (hasAutomatic ? 1 : 0) ||
                !request.Payload.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
                !schema.TryGetInt32(out var version) || version != 1)
            {
                diagnostics?.Rejected(nameof(ArgumentException));
                return new(BridgeEnvelope.ErrorResponse(request,
                    new BridgeError(BridgeErrorCodes.InvalidEnvelope, "Invalid update check request.")), []);
            }
            // Looking for an update by hand is also the manual retry of a moved service.
            if (request.Name == RequestName && !automatic) RelayServicePolicy.Current.AllowMigratedRetry();
            if (request.Name == RequestName && installation?.CheckRecoveryAsync is { } recovery) {
                var recovered = await recovery(cancellationToken);
                // Failed/exhausted recovery must not hide normal release checks or
                // the existing manual-download guidance. Installation guards remain.
                if (recovered is not null && recovered.Status != "recovery-failed") return CheckResponse(request, recovered);
            }
            if (automatic && (ReadAutomaticEnabled?.Invoke() ?? _autoUpdate?.Snapshot.Enabled) == false)
                return CheckResponse(request, new("auto-disabled"));
            if (request.Name is RequestName or PrepareRequestName or HeroReadRequestName)
            {
                if (diagnostics is not null) diagnostics.Step = "admission";
                var admission = automatic ? network : _manualNetwork;
                networkWork = admission?.Enter(cancellationToken);
                if (admission is not null && networkWork is null) return Reject();
                networkDeadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, networkWork?.Token ?? CancellationToken.None);
                cancellationToken = networkDeadline.Token;
            }
            if (hero)
            {
                if (runtime is not FlutterInstallerUpdateSource installer ||
                    !request.Payload.TryGetProperty("version", out var expected) || expected.ValueKind != JsonValueKind.String ||
                    !request.Payload.TryGetProperty("offset", out var offset) || offset.ValueKind != JsonValueKind.Number ||
                    !offset.TryGetInt32(out var start) || start < 0) return Error(request);
                var chunk = await installer.ReadHeroAsync(expected.GetString()!, start, cancellationToken);
                cancellationToken.ThrowIfCancellationRequested();
                networkWork?.RequireCurrent();
                if (chunk is null || _disposed || request.SessionGeneration != generation()) return Error(request);
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, version = chunk.Version,
                    mediaType = chunk.MediaType, sha256 = chunk.Sha256, length = chunk.Length, offset = chunk.Offset,
                    nextOffset = chunk.NextOffset, chunk = chunk.Chunk, done = chunk.Done }, preserveRequestAccountContext: false), []);
            }
            if (installing)
            {
                if (diagnostics is not null) diagnostics.Step = "registration";
                if (installation is null) return Reject();
                if (diagnostics is not null) diagnostics.Step = "request";
                var key = request.Name == PrepareRequestName ? "version" : "ticket";
                if (!request.Payload.TryGetProperty(key, out var field) || field.ValueKind != JsonValueKind.String)
                    return Reject(nameof(ArgumentException));
                var value = field.GetString()!;
                if (request.Name == PrepareRequestName)
                {
                    if (value.Length > 96 || !Version.TryParse(value, out _)) return Reject(nameof(ArgumentException));
                    var active = true;
                    var lastTick = 0L;
                    string? lastPhase = null;
                    long lastBytes = -1;
                    // Use the shared domain event sequence supplied by composition.
                    // A private counter would suppress unrelated client events.
                    void Progress(FlutterUpdateProgress update)
                    {
                        if (!active || _disposed || cancellationToken.IsCancellationRequested ||
                            request.SessionGeneration != generation() || networkWork?.IsCurrent == false || progressEvent is null ||
                            update.Phase is not ("downloading" or "verifying" or "verified") ||
                            update.ReceivedBytes < lastBytes || update.ReceivedBytes < 0 ||
                            update.ReceivedBytes > 1024L * 1024 * 1024 ||
                            update.TotalBytes is <= 0 or > 1024L * 1024 * 1024 ||
                            update.TotalBytes is long total && update.ReceivedBytes > total) return;
                        var now = Environment.TickCount64;
                        if (lastPhase == update.Phase && now - lastTick < 150 &&
                            update.ReceivedBytes != update.TotalBytes) return;
                        lastTick = now; lastPhase = update.Phase; lastBytes = update.ReceivedBytes;
                        EventReady?.Invoke(progressEvent(request.SessionGeneration, new Dictionary<string, object?> {
                            ["schemaVersion"] = 1, ["requestId"] = request.CorrelationId,
                            ["version"] = value, ["phase"] = update.Phase,
                            ["receivedBytes"] = update.ReceivedBytes, ["totalBytes"] = update.TotalBytes
                        }));
                    }
                    FlutterUpdatePrepared prepared;
                    try {
                        // This check runs again at handoff, after the request's network lease has
                        // ended; the handoff itself uses no network. The lease is checked below.
                        diagnostics!.Step = "session";
                        prepared = await installation.PrepareAsync(value,
                            () => !_disposed && request.SessionGeneration == generation(), cancellationToken, Progress, diagnostics);
                    }
                    finally { active = false; }
                    networkWork?.RequireCurrent();
                    return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, ticket = prepared.Ticket,
                        version = prepared.Version }, preserveRequestAccountContext: false), []);
                }
                if (!Guid.TryParseExact(value, "N", out _)) return Error(request);
                await installation.HandoffAsync(value,
                    () => !_disposed && request.SessionGeneration == generation(), cancellationToken);
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, accepted = true },
                    preserveRequestAccountContext: false), []);
            }
            if (request.Name == ReadyRequestName)
            {
                if (startupReporter is null && firstFrameReady is null) return Error(request);
                if (startupReporter is not null) await startupReporter.ReportFirstFrameAsync(cancellationToken);
                cancellationToken.ThrowIfCancellationRequested();
                if (_disposed || request.SessionGeneration != generation()) return Error(request);
                firstFrameReady?.Invoke();
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, reported = true },
                    preserveRequestAccountContext: false), []);
            }
            ApplicationUpdateCheck result;
            try
            {
                for (var attempt = 0; ; attempt++)
                {
                    var since = _autoUpdate?.NewsVersion ?? 0;
                    result = runtime is null ? new("channel-unconfigured") : await runtime.CheckForUpdateAsync(cancellationToken);
                    // The channel was switched or a newer answer arrived meanwhile: ask again, and never
                    // hand out a late answer.
                    if (runtime is null || _autoUpdate?.NoteManualCheck(result, since) != false) break;
                    if (attempt == 2) return Error(request);
                }
            }
            catch (Exception error) when (error is InvalidDataException or JsonException or System.Security.Cryptography.CryptographicException)
            {
                // An untrusted/malformed release is not a transient network failure.
                // Never expose its version, notes, URL, or parser detail to the UI.
                result = new("verification-failed");
            }
            cancellationToken.ThrowIfCancellationRequested();
            networkWork?.RequireCurrent();
            if (_disposed || request.SessionGeneration != generation()) return Error(request);
            // Dictionary values retain explicit nulls even when the envelope's
            // object serializer omits null properties. Flutter expects all five keys.
            return new(BridgeEnvelope.Response(request, new Dictionary<string, object?> {
                ["schemaVersion"] = 1, ["state"] = result.Status, ["currentVersion"] = currentVersion(),
                ["availableVersion"] = result.Version, ["notes"] = result.Notes
            }, preserveRequestAccountContext: false), []);
        }
        catch (OperationCanceledException error)
        {
            diagnostics?.Failed(error);
            return new(BridgeEnvelope.CancelledResponse(request), []);
        }
        catch (InstalledUpdateVersionMismatchException error) when (request.Name is PrepareRequestName or HandoffRequestName)
        {
            diagnostics?.Failed(error);
            if (_disposed || request.SessionGeneration != generation()) return Error(request);
            return new(BridgeEnvelope.ErrorResponse(request,
                new BridgeError(InstalledUpdateVersionMismatchException.Code, "Installed version verification failed.")), []);
        }
        catch (Exception error)
        {
            diagnostics?.Failed(error);
            return Error(request);
        }
        finally { networkDeadline?.Dispose(); networkWork?.Dispose(); }
    }

    private BridgeDispatchBatch CheckResponse(BridgeEnvelope request, ApplicationUpdateCheck result) => new(
        BridgeEnvelope.Response(request, new Dictionary<string, object?> {
            ["schemaVersion"] = 1, ["state"] = result.Status, ["currentVersion"] = currentVersion(),
            ["availableVersion"] = result.Version, ["notes"] = result.Notes
        }, preserveRequestAccountContext: false), []);

    private BridgeDispatchBatch DispatchAuto(BridgeEnvelope request)
    {
        if (_autoUpdate is null) return Error(request);
        if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
            request.Payload.ValueKind != JsonValueKind.Object) return InvalidAuto(request);
        var schema = false;
        bool? enabled = null;
        bool? testChannel = null;
        var writing = request.Name == AutoPreferencesRequestName;
        foreach (var field in request.Payload.EnumerateObject())
        {
            switch (field.Name)
            {
                case "schemaVersion" when !schema && field.Value.ValueKind == JsonValueKind.Number &&
                    field.Value.TryGetInt32(out var version) && version == 1:
                    schema = true;
                    break;
                case "enabled" when writing && enabled is null && IsBoolean(field.Value):
                    enabled = field.Value.GetBoolean();
                    break;
                case "testChannel" when writing && testChannel is null && IsBoolean(field.Value):
                    testChannel = field.Value.GetBoolean();
                    break;
                default:
                    return InvalidAuto(request);
            }
        }
        if (!schema) return InvalidAuto(request);
        var snapshot = writing ? _autoUpdate.SetPreferences(enabled, testChannel) : _autoUpdate.Snapshot;
        return new(BridgeEnvelope.Response(request, snapshot, preserveRequestAccountContext: false), []);
    }

    private static bool IsBoolean(JsonElement field) => field.ValueKind is JsonValueKind.True or JsonValueKind.False;

    private static BridgeDispatchBatch InvalidAuto(BridgeEnvelope request) => new(BridgeEnvelope.ErrorResponse(request,
        new BridgeError(BridgeErrorCodes.InvalidEnvelope, "Invalid automatic update request.")), []);

    private void PublishAutoState(AutoUpdateSnapshot snapshot)
    {
        if (_disposed || _autoEvent is null) return;
        try { EventReady?.Invoke(_autoEvent(generation(), snapshot)); }
        catch (OperationCanceledException) { }
    }

    private static BridgeDispatchBatch Error(BridgeEnvelope request) => new(
        BridgeEnvelope.ErrorResponse(request, new BridgeError("applicationUpdates.unavailable", "Update check unavailable.", true)), []);
    public void Dispose()
    {
        _disposed = true;
        if (_autoUpdate is not null) _autoUpdate.Changed -= PublishAutoState;
        if (terms is not null) _ = _manualNetwork!.RetireAsync();
        runtime?.Dispose();
    }
}
