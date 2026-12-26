namespace StarBridge.HostRuntime.Settings;

using StarBridge.NativeBridge;
using System.Text.Json;

public sealed class ApplicationPreferencesBridgeDispatcher : IBridgeRequestDispatcher
{
    public static IReadOnlyList<string> AdvertisedCapabilities { get; } =
        ["applicationPreferences.read", "applicationPreferences.write", "applicationPreferences.menu", "applicationPreferences.menu.recovery", "applicationPreferences.menu.startup", "applicationPreferences.menu.externalBrowser"];

    private readonly IApplicationPreferencesStore _store;
    private readonly IApplicationStartupRegistration _startupRegistration;
    private readonly Func<long> _generation;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private ApplicationPreferencesReadResult? _current;
    private readonly MenuPreferencesStore? _menu;
    private readonly MenuSessionRecoveryStore? _menuRecovery;
    // Device-local, account-free: local mode can use the default-browser window too.
    private readonly MenuExternalBrowserStore? _externalBrowser;
    public IMenuHotkeyPreferences? MenuHotkeyPreferences => _menu;
    private readonly Lazy<string?> _initialLocale;
    private readonly Lazy<ApplicationPreferencesSnapshot> _initialPresentation;
    public string CurrentAppearanceMode => Volatile.Read(ref _current)?.Snapshot.AppearanceMode ?? _initialPresentation.Value.AppearanceMode;
    internal ApplicationPreferencesSnapshot TelemetryPreferences =>
        Volatile.Read(ref _current)?.Snapshot ?? _store.Load().Snapshot;

    // Share the device store and its write gate. Leave startup reconciliation to Current().
    internal async Task<ApplicationPreferencesSnapshot> SaveTelemetryAsync(
        Func<ApplicationPreferencesSnapshot, ApplicationPreferencesSnapshot> update, CancellationToken token)
    {
        await _gate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            var next = update((_current ?? _store.Load()).Snapshot);
            _store.Save(next);
            if (_current != null)
                Volatile.Write(ref _current, _current with { Snapshot = next });
            return next;
        }
        finally { _gate.Release(); }
    }

    // The health reader polls this; it only ever reads the committed snapshot.
    public bool CurrentReadOwnHealth => Volatile.Read(ref _current)?.Snapshot.ReadOwnHealth ?? _initialPresentation.Value.ReadOwnHealth;
    public bool CurrentReadOwnHealthInBackground => Volatile.Read(ref _current)?.Snapshot.ReadOwnHealthInBackground ?? _initialPresentation.Value.ReadOwnHealthInBackground;
    public bool CurrentReduceMotion => (Volatile.Read(ref _current)?.Snapshot.MotionPreference ?? _initialPresentation.Value.MotionPreference) == "reduce";

    // Native presentation reads the committed immutable snapshot, never a Flutter
    // draft. Before the first request, seed it without applying startup settings.
    public string? CurrentLocaleOverride
    {
        get
        {
            var current = Volatile.Read(ref _current);
            return current is null ? _initialLocale.Value : current.Snapshot.LocaleOverride;
        }
    }
    private bool _disposed;

    public ApplicationPreferencesBridgeDispatcher(
        string dataRoot,
        Func<long>? generation = null,
        string? applicationExecutablePath = null)
        : this(
            new ApplicationPreferencesStore(dataRoot),
            string.IsNullOrWhiteSpace(applicationExecutablePath)
                ? new InertApplicationStartupRegistration()
                : new WindowsApplicationStartupRegistration(applicationExecutablePath),
            generation)
    {
        _menu = new MenuPreferencesStore(dataRoot);
        _menuRecovery = new MenuSessionRecoveryStore(dataRoot);
        _externalBrowser = new MenuExternalBrowserStore(dataRoot);
    }

    internal ApplicationPreferencesBridgeDispatcher(
        IApplicationPreferencesStore store,
        Func<long>? generation = null)
        : this(store, new InertApplicationStartupRegistration(), generation)
    {
    }

    internal ApplicationPreferencesBridgeDispatcher(
        IApplicationPreferencesStore store,
        IApplicationStartupRegistration startupRegistration,
        Func<long>? generation = null)
    {
        _store = store ?? throw new ArgumentNullException(nameof(store));
        _startupRegistration = startupRegistration ??
                               throw new ArgumentNullException(nameof(startupRegistration));
        _generation = generation ?? (() => 0);
        _initialLocale = new(() => _store.Load().Snapshot.LocaleOverride);
        _initialPresentation = new(() => _store.Load().Snapshot);
    }

    public event Action<BridgeEnvelope>? EventReady
    {
        add { }
        remove { }
    }

    // Inspect saved device choices without Current() synchronizing Windows startup
    // or caching a recovered default as the running application's preferences.
    internal async ValueTask<ApplicationPreferencesReadResult> InspectLocalSetupAsync(
        CancellationToken cancellationToken = default)
    {
        await _gate.WaitAsync(cancellationToken);
        try
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            cancellationToken.ThrowIfCancellationRequested();
            return _store.Load();
        }
        finally { _gate.Release(); }
    }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(
        BridgeEnvelope request,
        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(request);
        await _gate.WaitAsync(cancellationToken);
        try
        {
            ValidateRequest(request);
            var response = request.Name switch
            {
                ApplicationPreferencesRequestNames.Get => Read(request),
                ApplicationPreferencesRequestNames.Update => Update(request),
                "applicationPreferences.menu.get" => ReadMenu(request),
                "applicationPreferences.menu.update" => WriteMenu(request),
                "applicationPreferences.menu.begin" => BeginMenu(request),
                "applicationPreferences.menu.finish" => FinishMenu(request),
                "applicationPreferences.menu.startup" => StartupMenu(request),
                "applicationPreferences.menu.externalBrowser.get" => ReadExternalBrowser(request),
                "applicationPreferences.menu.externalBrowser.update" => WriteExternalBrowser(request),
                _ => throw new BridgeProtocolException(
                    BridgeErrorCodes.InvalidEnvelope,
                    "Unsupported application preferences request.")
            };
            return new BridgeDispatchBatch(response, []);
        }
        catch (ApplicationPreferencesException exception)
        {
            return Error(request, exception.Code, exception.Retryable);
        }
        catch (BridgeProtocolException exception)
        {
            return Error(request, exception.Code);
        }
        catch (OperationCanceledException)
        {
            return new BridgeDispatchBatch(BridgeEnvelope.CancelledResponse(request), []);
        }
        catch (Exception)
        {
            return Error(request, BridgeErrorCodes.Disconnected, retryable: true);
        }
        finally
        {
            _gate.Release();
        }
    }

    private void ValidateRequest(BridgeEnvelope request)
    {
        BridgeEnvelopeValidator.ValidateWireShape(request);
        BridgeEnvelopeValidator.RequireCurrentVersion(request);
        if (request.MessageType != BridgeMessageTypes.Request)
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                "Application preferences dispatcher only accepts requests.");
        }
        if (request.SessionGeneration != _generation())
        {
            throw new BridgeStaleGenerationException(
                request.SessionGeneration,
                _generation());
        }
        if (request.AccountContext is not null)
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                "Application preferences must not include account context.");
        }
        RequireSchemaVersion(request.Payload);
    }

    private BridgeEnvelope Read(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion");
        return ToResponse(request, Current());
    }

    private BridgeEnvelope ReadMenu(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion");
        var value = _menu?.Read() ?? MenuPreferencesStore.Default;
        return MenuResponse(request, value);
    }

    private BridgeEnvelope WriteMenu(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion", "expectedRevision", "layout", "settings", "tools");
        if (_menu is null) throw new ApplicationPreferencesException("menuPreferences.unavailable", "Storage unavailable");
        var revision = RequireNonNegativeInt64(request.Payload, "expectedRevision");
        var value = _menu.Save(revision, RequireObject(request.Payload, "layout"), RequireObject(request.Payload, "settings"), request.Payload.TryGetProperty("tools", out var tools) ? RequireObject(request.Payload, "tools") : null);
        return MenuResponse(request, value);
    }

    private BridgeEnvelope BeginMenu(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion");
        if (_menuRecovery is null) throw new ApplicationPreferencesException("menuRecovery.unavailable", "Storage unavailable");
        var session = _menuRecovery.Begin();
        return BridgeEnvelope.Response(request, new { schemaVersion = 1, token = session.Token, previousInterrupted = session.PreviousInterrupted }, preserveRequestAccountContext: false);
    }

    private BridgeEnvelope FinishMenu(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion", "token");
        if (_menuRecovery is null || !request.Payload.TryGetProperty("token", out var token) ||
            token.ValueKind != JsonValueKind.String || !MenuSessionRecoveryStore.ValidToken(token.GetString()))
            throw new ApplicationPreferencesException("menuRecovery.invalid_value", "Invalid session token");
        _menuRecovery.Finish(token.GetString()!);
        return BridgeEnvelope.Response(request, new { schemaVersion = 1, clean = true }, preserveRequestAccountContext: false);
    }

    private BridgeEnvelope StartupMenu(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion", "token");
        if (_menu is null || !request.Payload.TryGetProperty("token", out var token) ||
            token.ValueKind != JsonValueKind.String || !MenuSessionRecoveryStore.ValidToken(token.GetString()))
            throw new ApplicationPreferencesException("menuStartup.invalid_value", "Invalid startup request");
        return BridgeEnvelope.Response(request, new { schemaVersion = 1, safe = _menu.BeginStartup(token.GetString()!) }, preserveRequestAccountContext: false);
    }

    private BridgeEnvelope ReadExternalBrowser(BridgeEnvelope request)
    {
        RejectUnknownProperties(request.Payload, "schemaVersion");
        var value = _externalBrowser?.ReadStrict() ?? MenuExternalBrowserStore.Default;
        return BridgeEnvelope.Response(request, MenuExternalBrowserStore.Payload(value), preserveRequestAccountContext: false);
    }

    // A partial patch: {schemaVersion, patch: {mode?, fallbackNoticeShown?, bounds?}}.
    private BridgeEnvelope WriteExternalBrowser(BridgeEnvelope request)
    {
        var fields = request.Payload.EnumerateObject().ToList();
        if (fields.Any(p => p.Name is not ("schemaVersion" or "patch")) ||
            fields.Count(p => p.Name == "patch") != 1 || fields.Count(p => p.Name == "schemaVersion") != 1 ||
            !request.Payload.TryGetProperty("patch", out var patch))
            throw new ApplicationPreferencesException("menuExternalBrowser.invalid", "Invalid external browser preference");
        if (_externalBrowser is null) throw new ApplicationPreferencesException("menuExternalBrowser.unavailable", "Storage unavailable", true);
        var value = _externalBrowser.Update(patch);
        return BridgeEnvelope.Response(request, MenuExternalBrowserStore.Payload(value), preserveRequestAccountContext: false);
    }

    private static BridgeEnvelope MenuResponse(BridgeEnvelope request, MenuPreferencesStore.Snapshot value) =>
        BridgeEnvelope.Response(request, MenuPayload(value), preserveRequestAccountContext: false);

    private static Dictionary<string, object?> MenuPayload(MenuPreferencesStore.Snapshot value)
    {
        var payload = new Dictionary<string, object?>
        {
            ["schemaVersion"] = 1,
            ["revision"] = value.Revision,
            ["layout"] = value.Layout,
            ["settings"] = value.Settings
        };
        if (value.Tools is { } tools) payload["tools"] = tools;
        // D402: read-only, never saved back. The menu opens SCM favourites on
        // the website root of the region startup resolved (one of two roots).
        payload["scmWebsiteRoot"] = StarBridge.HostRuntime.Auth.ScmWebsiteRouting.CurrentRoot.AbsoluteUri;
        return payload;
    }

    private BridgeEnvelope Update(BridgeEnvelope request)
    {
        RejectUnknownProperties(
            request.Payload,
            "schemaVersion",
            "expectedRevision",
            "patch");
        var expectedRevision = RequireNonNegativeInt64(request.Payload, "expectedRevision");
        var patch = RequireObject(request.Payload, "patch");
        RejectUnknownProperties(
            patch,
            "localeOverride",
            "appearanceMode",
            "motionPreference",
            "interactionStyle",
            "appearancePreviewGuideSeen",
            "holidayAppearance",
            "performanceMode",
            "showOrganizationPresence",
            "readOwnHealth",
            "readOwnHealthInBackground",
            "applicationBehavior");
        if (!patch.EnumerateObject().Any())
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                "Application preferences patch must not be empty.");
        }

        var current = Current();
        if (expectedRevision != current.Snapshot.Revision)
        {
            throw new ApplicationPreferencesException(
                ApplicationPreferencesStableErrors.RevisionConflict,
                "Application preferences changed.",
                retryable: true);
        }

        var next = ApplyPatch(current.Snapshot, patch).Normalize() with
        {
            Revision = checked(current.Snapshot.Revision + 1)
        };
        if (!next.IsSupported())
        {
            throw new ApplicationPreferencesException(
                ApplicationPreferencesStableErrors.InvalidValue,
                "Application preferences contain an unsupported value.");
        }
        var startupRegistrationChanged =
            next.LaunchAtStartup != current.Snapshot.LaunchAtStartup ||
            (!current.Snapshot.StartupChoiceMade && next.StartupChoiceMade);
        if (startupRegistrationChanged &&
            !_startupRegistration.TrySave(next.LaunchAtStartup, current.Snapshot.LaunchAtStartup,
                () => _store.Save(next), out _))
        {
            throw new ApplicationPreferencesException(
                ApplicationPreferencesStableErrors.StartupRegistrationFailed,
                "Windows startup registration could not be updated.",
                retryable: true);
        }

        if (!startupRegistrationChanged) _store.Save(next);
        Volatile.Write(ref _current, new ApplicationPreferencesReadResult(
            next,
            ApplicationPreferencesStorageStates.Ready));
        return ToResponse(request, _current);
    }

    private ApplicationPreferencesReadResult Current()
    {
        if (_current is not null)
        {
            return _current;
        }

        var loaded = _store.Load();
        if (loaded.Snapshot.StartupChoiceMade &&
            !_startupRegistration.TrySetEnabled(
                loaded.Snapshot.LaunchAtStartup,
                out var startupError))
        {
            // Initial reconciliation is best-effort. Cache the saved preferences
            // below so unrelated reads/writes stay usable; retry on next launch.
            // Never forward arbitrary registration details (which may contain paths).
            var exceptionType = startupError switch
            {
                nameof(IOException) => nameof(IOException),
                nameof(UnauthorizedAccessException) => nameof(UnauthorizedAccessException),
                nameof(System.Security.SecurityException) => nameof(System.Security.SecurityException),
                _ => "unknown"
            };
            try
            {
                System.Diagnostics.Trace.TraceWarning("{0} ({1}).",
                    ApplicationPreferencesStableErrors.StartupRegistrationFailed, exceptionType);
            }
            catch (Exception) { /* A trace listener must not interrupt preferences loading. */ }
        }

        if (loaded.MigrationPending)
        {
            // One atomic write carries both the migrated style and the
            // "migration done" flag. If it fails the file stays as it was, the
            // migrated value is still used in memory, and the next save (or
            // next start) writes it.
            try
            {
                _store.Save(loaded.Snapshot);
            }
            catch (ApplicationPreferencesException)
            {
            }

            loaded = loaded with { MigrationPending = false };
        }

        Volatile.Write(ref _current, loaded);
        return loaded;
    }

    private static ApplicationPreferencesSnapshot ApplyPatch(
        ApplicationPreferencesSnapshot current,
        JsonElement patch)
    {
        var localeOverride = current.LocaleOverride;
        if (patch.TryGetProperty("localeOverride", out var localeValue))
        {
            localeOverride = localeValue.ValueKind switch
            {
                JsonValueKind.Null => null,
                JsonValueKind.String when !string.IsNullOrWhiteSpace(localeValue.GetString()) =>
                    localeValue.GetString()!.Trim(),
                _ => throw new BridgeProtocolException(
                    BridgeErrorCodes.InvalidEnvelope,
                    "localeOverride must be null or a non-empty string.")
            };
        }

        var appearanceMode = patch.TryGetProperty("appearanceMode", out var appearanceValue)
            ? RequireNonEmptyString(appearanceValue, "appearanceMode")
            : current.AppearanceMode;
        var motionPreference = patch.TryGetProperty("motionPreference", out var motionValue)
            ? RequireNonEmptyString(motionValue, "motionPreference")
            : current.MotionPreference;

        var launchAtStartup = current.LaunchAtStartup;
        var keepRunningInBackground = current.KeepRunningInBackground;
        var startMinimized = current.StartMinimized;
        var startupChoiceMade = current.StartupChoiceMade;
        var closeBehaviorChoiceMade = current.CloseBehaviorChoiceMade;
        var backgroundHintShown = current.BackgroundHintShown;
        if (patch.TryGetProperty("applicationBehavior", out var behavior))
        {
            if (behavior.ValueKind != JsonValueKind.Object)
            {
                throw new BridgeProtocolException(
                    BridgeErrorCodes.InvalidEnvelope,
                    "applicationBehavior must be an object.");
            }
            RejectUnknownProperties(
                behavior,
                "launchAtStartup",
                "keepRunningInBackground",
                "startMinimized",
                "startupChoiceMade",
                "closeBehaviorChoiceMade",
                "backgroundHintShown");
            launchAtStartup = RequireBoolean(behavior, "launchAtStartup");
            keepRunningInBackground = RequireBoolean(behavior, "keepRunningInBackground");
            startMinimized = RequireBoolean(behavior, "startMinimized");
            startupChoiceMade = RequireBoolean(behavior, "startupChoiceMade");
            closeBehaviorChoiceMade = RequireBoolean(behavior, "closeBehaviorChoiceMade");
            backgroundHintShown = RequireBoolean(behavior, "backgroundHintShown");
        }

        return current with
        {
            LocaleOverride = localeOverride,
            AppearanceMode = appearanceMode,
            MotionPreference = motionPreference,
            InteractionStyle = patch.TryGetProperty("interactionStyle", out var interactionValue)
                ? RequireNonEmptyString(interactionValue, "interactionStyle") : current.InteractionStyle,
            // Only the settings choice sends interactionStyle; from then on the
            // user's pick (including "standard") is never migrated.
            InteractionStyleChoiceMade = current.InteractionStyleChoiceMade ||
                                         patch.TryGetProperty("interactionStyle", out _),
            AppearancePreviewGuideSeen = patch.TryGetProperty("appearancePreviewGuideSeen", out _)
                ? RequireBoolean(patch, "appearancePreviewGuideSeen") : current.AppearancePreviewGuideSeen,
            HolidayAppearance = patch.TryGetProperty("holidayAppearance", out _)
                ? RequireBoolean(patch, "holidayAppearance") : current.HolidayAppearance,
            PerformanceMode = patch.TryGetProperty("performanceMode", out _)
                ? RequireBoolean(patch, "performanceMode") : current.PerformanceMode,
            ShowOrganizationPresence = patch.TryGetProperty("showOrganizationPresence", out _)
                ? RequireBoolean(patch, "showOrganizationPresence") : current.ShowOrganizationPresence,
            ReadOwnHealth = patch.TryGetProperty("readOwnHealth", out _)
                ? RequireBoolean(patch, "readOwnHealth") : current.ReadOwnHealth,
            ReadOwnHealthInBackground = patch.TryGetProperty("readOwnHealthInBackground", out _)
                ? RequireBoolean(patch, "readOwnHealthInBackground") : current.ReadOwnHealthInBackground,
            LaunchAtStartup = launchAtStartup,
            KeepRunningInBackground = keepRunningInBackground,
            StartMinimized = startMinimized,
            StartupChoiceMade = startupChoiceMade,
            CloseBehaviorChoiceMade = closeBehaviorChoiceMade,
            BackgroundHintShown = backgroundHintShown
        };
    }

    private static BridgeEnvelope ToResponse(
        BridgeEnvelope request,
        ApplicationPreferencesReadResult result) =>
        BridgeEnvelope.Response(
            request,
            new
            {
                schemaVersion = result.Snapshot.SchemaVersion,
                revision = result.Snapshot.Revision,
                storageState = result.StorageState,
                preferences = new Dictionary<string, object?>
                {
                    ["localeOverride"] = result.Snapshot.LocaleOverride,
                    ["appearanceMode"] = result.Snapshot.AppearanceMode,
                    ["motionPreference"] = result.Snapshot.MotionPreference,
                    ["interactionStyle"] = result.Snapshot.InteractionStyle,
                    ["appearancePreviewGuideSeen"] = result.Snapshot.AppearancePreviewGuideSeen,
                    ["holidayAppearance"] = result.Snapshot.HolidayAppearance,
                    ["performanceMode"] = result.Snapshot.PerformanceMode,
                    ["showOrganizationPresence"] = result.Snapshot.ShowOrganizationPresence,
                    ["readOwnHealth"] = result.Snapshot.ReadOwnHealth,
                    ["readOwnHealthInBackground"] = result.Snapshot.ReadOwnHealthInBackground,
                    ["applicationBehavior"] = new Dictionary<string, object?>
                    {
                        ["launchAtStartup"] = result.Snapshot.LaunchAtStartup,
                        ["keepRunningInBackground"] = result.Snapshot.KeepRunningInBackground,
                        ["startMinimized"] = result.Snapshot.StartMinimized,
                        ["startupChoiceMade"] = result.Snapshot.StartupChoiceMade,
                        ["closeBehaviorChoiceMade"] = result.Snapshot.CloseBehaviorChoiceMade,
                        ["backgroundHintShown"] = result.Snapshot.BackgroundHintShown
                    }
                }
            },
            preserveRequestAccountContext: false);

    private static BridgeDispatchBatch Error(
        BridgeEnvelope request,
        string code,
        bool retryable = false) =>
        new(
            BridgeEnvelope.ErrorResponse(
                request,
                new BridgeError(code, "Application preferences operation failed.", retryable)),
            []);

    private static void RequireSchemaVersion(JsonElement payload)
    {
        if (payload.ValueKind != JsonValueKind.Object ||
            !payload.TryGetProperty("schemaVersion", out var value) ||
            value.ValueKind != JsonValueKind.Number ||
            !value.TryGetInt32(out var version) ||
            version != ApplicationPreferencesSchema.Version)
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                "Application preferences schema version is invalid.");
        }
    }

    private static JsonElement RequireObject(JsonElement payload, string name)
    {
        if (!payload.TryGetProperty(name, out var value) ||
            value.ValueKind != JsonValueKind.Object)
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                $"{name} must be an object.");
        }
        return value;
    }

    private static long RequireNonNegativeInt64(JsonElement payload, string name)
    {
        if (!payload.TryGetProperty(name, out var value) ||
            value.ValueKind != JsonValueKind.Number ||
            !value.TryGetInt64(out var result) ||
            result < 0)
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                $"{name} must be a non-negative integer.");
        }
        return result;
    }

    private static string RequireNonEmptyString(JsonElement value, string name)
    {
        if (value.ValueKind != JsonValueKind.String ||
            string.IsNullOrWhiteSpace(value.GetString()))
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                $"{name} must be a non-empty string.");
        }
        return value.GetString()!.Trim();
    }

    private static bool RequireBoolean(JsonElement payload, string name)
    {
        if (!payload.TryGetProperty(name, out var value) ||
            value.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                $"{name} must be a boolean.");
        }
        return value.GetBoolean();
    }

    private static void RejectUnknownProperties(
        JsonElement payload,
        params string[] allowed)
    {
        if (payload.ValueKind != JsonValueKind.Object)
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                "Application preferences payload must be an object.");
        }

        var names = new HashSet<string>(allowed, StringComparer.Ordinal);
        foreach (var property in payload.EnumerateObject())
        {
            if (!names.Contains(property.Name))
            {
                throw new BridgeProtocolException(
                    BridgeErrorCodes.InvalidEnvelope,
                    $"Unexpected property '{property.Name}'.");
            }
        }
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }
        _disposed = true;
        _gate.Dispose();
    }
}
