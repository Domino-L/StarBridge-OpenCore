namespace StarBridge.NativeBridge;

public static class BridgeHostEventNames
{
    public const string RallyHotkey = "officialFleet.rallyHotkey";
}

public sealed record BridgeProtocolRange(int Minimum, int Maximum);

public sealed record BridgeHelloRequest(
    BridgeProtocolRange Protocols,
    IReadOnlyList<string> Capabilities);

public sealed record BridgeHelloResponse(
    int SelectedProtocol,
    IReadOnlyList<string> HostCapabilities,
    string HostInstanceId,
    long SessionGeneration,
    int MaximumFrameBytes);

public static class BridgeHandshake
{
    public static BridgeHelloResponse Negotiate(
        BridgeHelloRequest request,
        IEnumerable<string> hostCapabilities,
        string hostInstanceId,
        long sessionGeneration)
    {
        ArgumentNullException.ThrowIfNull(request);
        ArgumentNullException.ThrowIfNull(hostCapabilities);

        if (request.Protocols.Minimum > BridgeProtocol.CurrentVersion ||
            request.Protocols.Maximum < BridgeProtocol.CurrentVersion)
        {
            throw new BridgeProtocolVersionException(
                $"Client supports {request.Protocols.Minimum}-{request.Protocols.Maximum}; " +
                $"host supports {BridgeProtocol.CurrentVersion}.");
        }

        if (string.IsNullOrWhiteSpace(hostInstanceId))
        {
            throw new ArgumentException("Host instance ID is required.", nameof(hostInstanceId));
        }

        return new BridgeHelloResponse(
            BridgeProtocol.CurrentVersion,
            hostCapabilities.Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray(),
            hostInstanceId,
            sessionGeneration,
            BridgeProtocol.MaximumFrameBytes);
    }
}

public static class BridgeEnvelopeValidator
{
    public static void ValidateWireShape(BridgeEnvelope envelope)
    {
        ArgumentNullException.ThrowIfNull(envelope);

        if (envelope.ProtocolVersion <= 0)
        {
            throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Protocol version must be positive.");
        }

        if (string.IsNullOrWhiteSpace(envelope.Name))
        {
            throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Message name is required.");
        }

        if (envelope.SessionGeneration < 0)
        {
            throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Session generation cannot be negative.");
        }

        if (envelope.AccountContext is { IsComplete: false })
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.AccountContextRequired,
                "Account context must include environment, authority, and subject.");
        }

        switch (envelope.MessageType)
        {
            case BridgeMessageTypes.Request:
                RequireCorrelation(envelope);
                break;
            case BridgeMessageTypes.Response:
                RequireCorrelation(envelope);
                ValidateResponse(envelope);
                break;
            case BridgeMessageTypes.Event:
                if (envelope.Sequence is null or < 0)
                {
                    throw new BridgeProtocolException(
                        BridgeErrorCodes.InvalidEnvelope,
                        "Events require a non-negative sequence.");
                }
                break;
            default:
                throw new BridgeProtocolException(
                    BridgeErrorCodes.InvalidEnvelope,
                    $"Unsupported message type '{envelope.MessageType}'.");
        }
    }

    public static void RequireCurrentVersion(BridgeEnvelope envelope)
    {
        if (envelope.ProtocolVersion != BridgeProtocol.CurrentVersion)
        {
            throw new BridgeProtocolVersionException(
                $"Received protocol {envelope.ProtocolVersion}; expected {BridgeProtocol.CurrentVersion}.");
        }
    }

    public static void RequireAccountContext(string requestName, BridgeAccountContext? context)
    {
        if (BridgeRequestPolicy.RequiresAccountContext(requestName) && context is not { IsComplete: true })
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.AccountContextRequired,
                $"Request '{requestName}' requires a complete account context.");
        }
    }

    private static void RequireCorrelation(BridgeEnvelope envelope)
    {
        if (string.IsNullOrWhiteSpace(envelope.CorrelationId))
        {
            throw new BridgeProtocolException(
                BridgeErrorCodes.InvalidEnvelope,
                $"{envelope.MessageType} messages require a correlation ID.");
        }
    }

    private static void ValidateResponse(BridgeEnvelope envelope)
    {
        if (envelope.Status is not (
            BridgeResponseStatuses.Ok or
            BridgeResponseStatuses.Error or
            BridgeResponseStatuses.Cancelled))
        {
            throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Response status is invalid.");
        }

        if (envelope.Status == BridgeResponseStatuses.Error && envelope.Error is null)
        {
            throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Error responses require an error body.");
        }
    }
}

public static class BridgeRequestPolicy
{
    private static readonly HashSet<string> OutOfBandControlRequests = new(StringComparer.Ordinal)
    {
        "account.cancelLogin",
        "bridge.cancel",
        "host.shutdown"
    };

    private static readonly HashSet<string> AccountAgnosticRequests = new(StringComparer.Ordinal)
    {
        "host.hello",
        "host.ready",
        "host.getGamePresence",
        "host.shutdown",
        "account.getCurrent",
        "onboarding.startup.read",
        "account.sendPasswordResetCode",
        "account.confirmPasswordReset",
        "account.loginLegacy",
        "account.login",
        "account.cancelLogin",
        "applicationPreferences.get",
        "applicationPreferences.update",
        "applicationPreferences.menu.get",
        "applicationPreferences.menu.update",
        "applicationPreferences.menu.startup",
        // Device-local default-browser window choice; Host rejects account context.
        "applicationPreferences.menu.externalBrowser.get",
        "applicationPreferences.menu.externalBrowser.update",
        // Generation and current signed-in owner are checked by the Host menu
        // dispatcher; the renderer must not copy account credentials here.
        "menuHotkey.attach",
        "menuHotkey.window",
        "menuHotkey.companion",
        "menuHotkey.detach",
        "menuHotkey.settings.get",
        "menuHotkey.settings.update",
        // The resume dispatcher derives the authenticated owner inside Host,
        // never from a renderer-supplied account context or file key.
        "menuBrowserResume.read",
        "menuBrowserResume.update",
        "menuBrowserResume.remember",
        // Device-local destination intents; no renderer paths or account context.
        "menuScreenshotDirectory.read",
        "menuScreenshotDirectory.choose",
        "menuScreenshotDirectory.reset",
        "menuScreenshotDirectory.open",
        "menuScreenshotDirectory.chooseDraft",
        "menuScreenshotDirectory.commitDraft",
        "notificationAudio.read",
        "notificationDnd.read",
        "notificationDnd.turnOn",
        "notificationDnd.turnOff",
        "notificationDnd.save",
        "playReminder.read",
        // One local file, read when the page opens; no account owns it.
        "keyBindings.read",
        "keyBindings.saveView",
        "execHangar.read",
        "execHangar.refresh",
        "execHangar.save",
        "execHangar.start",
        "execHangar.continuous",
        "execHangar.stop",
        "execHangar.extend",
        "execHangar.addHour",
        "execHangar.restore",
        "execHangar.preview",
        "execHangar.test",
        "execHangar.gameOverlay.read",
        "execHangar.gameOverlay.pin",
        "execHangar.gameOverlay.unpin",
        "playReminder.save",
        "notificationSettings.read",
        "notificationSettings.save",
        "notificationSettings.presentDesktop",
        "notificationSettings.testDesktop",
        "notificationSettings.clearDesktop",
        "notificationSettings.consumeActivation",
        "notificationSettings.previewRally",
        "notificationSettings.rallyAlerts",
        "notificationSettings.rallyHotkeys",
        "notificationAudio.save",
        "notificationAudio.preview",
        "notificationAudio.stop",
        "runtime.getSnapshot",
        "overlay.getState",
        "overlay.getWorkspace",
        "overlay.updateWorkspace",
        "overlay.nightfallSettings.save",
        "overlay.runtime.getState",
        "overlay.runtime.open",
        "overlay.runtime.close",
        "overlay.runtime.retry",
        // The visor drawn off screen for the layout editor from the draft; nothing is saved.
        "overlay.editorPreview.content",
        // Device-local one-time line after the 0.7.3 visor switch; no account owns it.
        "overlay.visorNotice.dismiss",
        // Device-local one-time line after the 0.7.4 switch to the new 夜影; no account owns it.
        "overlay.nightShadowNotice.dismiss",
        // Authenticated collection owner is derived inside Host, not supplied
        // by the renderer. This exact route cannot report usage or place items.
        "overlay.appearanceProgress.read",
        // Finite display intents. The Host derives owner/generation and rejects
        // caller account context; these exact routes cannot grant usage or access.
        "overlay.appearanceLivePreview.open",
        "overlay.appearanceLivePreview.update",
        "overlay.appearanceLivePreview.close",
        "overlay.appearanceLivePreview.protect",
        "overlay.appearanceLivePreview.playback",
        "overlay.appearanceLivePreview.renew",
        "overlay.preview",
        "overlay.update",
        "diagnostics.getSafeSummary",
        "diagnostics.getLoginReport",
        "diagnostics.openDataDirectory",
        "diagnostics.getDataLocation",
        "diagnostics.clearImageCache",
        "diagnostics.openInstalledApps",
        "diagnostics.flutterInstallation",
        "diagnostics.flutterInstallationExecute",
        "legal.getClientLicense",
        "legal.readTestBuildNotice",
        "legal.acceptTestBuildNotice",
        "diagnostics.getRuntimeFacts",
        "diagnostics.getOverlayRuntimeStatus",
        "diagnostics.getLocalEvents",
        "diagnostics.exportLocalEvents",
        "diagnostics.clearLocalEvents",
        "bridge.cancel",
        // Review of shared device choices does not grant onboarding completion.
        "onboarding.deviceReview.read",
        "onboarding.deviceReview.confirm",
        "onboarding.localStatistics.read",
        "onboarding.localStatistics.confirm",
        "onboarding.nativeOverlayObservation.read",
        "onboarding.onlineInstallation.read",
        "onboarding.onlineInstallation.install"
    };

    public static bool RequiresAccountContext(string requestName) =>
        !AccountAgnosticRequests.Contains(requestName);

    public static bool IsOutOfBandControl(string requestName) =>
        OutOfBandControlRequests.Contains(requestName);

    // These authenticated, cancellable waits have distinct bounded
    // slots in the account dispatcher. They must not occupy ordinary pipe workers.
    public static bool IsActivityWait(string requestName) =>
        requestName is "social.wait" or "communities.wait" or "officialFleet.wait";

    // Opening the in-game menu reads/writes the local menu preference stores.
    // Right after startup all ordinary workers can be waiting on private HTTP
    // for seconds; these bounded local requests get their own serial lane
    // instead of queueing behind them. (menuHotkey.window stays ordinary: it
    // waits on the overlay UI thread, and the renderer bounds that wait.)
    public static bool IsMenuInteraction(string requestName) =>
        requestName is "applicationPreferences.menu.get" or "applicationPreferences.menu.update"
            or "applicationPreferences.menu.begin" or "applicationPreferences.menu.finish"
            or "applicationPreferences.menu.startup"
            or "applicationPreferences.menu.externalBrowser.get" or "applicationPreferences.menu.externalBrowser.update";
}

public class BridgeProtocolException : Exception
{
    public BridgeProtocolException(string code, string message)
        : base(message)
    {
        Code = code;
    }

    public string Code { get; }
}

public sealed class BridgeProtocolVersionException : BridgeProtocolException
{
    public BridgeProtocolVersionException(string message)
        : base(BridgeErrorCodes.ProtocolIncompatible, message)
    {
    }
}

public sealed class BridgeStaleGenerationException : BridgeProtocolException
{
    public BridgeStaleGenerationException(long requestGeneration, long activeGeneration)
        : base(
            BridgeErrorCodes.StaleGeneration,
            $"Request generation {requestGeneration} is stale; active generation is {activeGeneration}.")
    {
    }
}

public sealed class BridgeDisconnectedException : BridgeProtocolException
{
    public BridgeDisconnectedException(string message, Exception? innerException = null)
        : base(BridgeErrorCodes.Disconnected, message)
    {
        if (innerException is not null)
        {
            Data[nameof(InnerException)] = innerException.GetType().Name;
        }
    }
}

public sealed class BridgeRemoteException : BridgeProtocolException
{
    public BridgeRemoteException(BridgeError error)
        : base(error.Code, error.Message)
    {
        Retryable = error.Retryable;
    }

    public bool Retryable { get; }
}
