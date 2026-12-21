using System.Text.Json;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private BridgeDispatchBatch ReadSignedOutGameStatus(BridgeEnvelope request, CancellationToken token)
    {
        BridgeDispatchBatch Error(string code) => new(
            BridgeEnvelope.ErrorResponse(request, new("gameLog." + code, "Game recognition is unavailable.", true)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            long ControlGeneration() => FirstUseMode?.ControlGeneration ?? Generation;
            var generation = ControlGeneration();
            bool Current() => !_disposed && generation == ControlGeneration() && _host.CurrentContext is null;
            if (request.MessageType != BridgeMessageTypes.Request ||
                request.SessionGeneration != generation || !Current())
                return Error("accountChanged");
            if (request.Payload.ValueKind != JsonValueKind.Object || request.Payload.EnumerateObject().Count() != 1 ||
                !request.Payload.TryGetProperty("schemaVersion", out var schema) ||
                schema.ValueKind != JsonValueKind.Number || !schema.TryGetInt32(out var version) || version != 1)
                return Error("invalid");
            var view = FirstUseGame?.ReadStatus(token) ?? new("unselected");
            token.ThrowIfCancellationRequested();
            if (!Current()) return Error("accountChanged");
            if (view.State == "unavailable") return Error("unavailable");
            var state = view.State switch
            {
                "ready" => "identified",
                "unselected" => "notSelected",
                "otherSource" => "differentInstallation",
                "processUnknown" => "unknown",
                "stopped" or "notRunning" or "reading" or "ambiguous" or "unreadable" or "waiting" => view.State,
                _ => "unknown"
            };
            var channel = view.Version ?? "LIVE";
            return new(BridgeEnvelope.Response(request, new {
                schemaVersion = 1, state, observedAtUtc = view.ObservedAt,
                enabled = view.SourceKey is not null && view.ListeningEnabled != false,
                localIdentityConfirmed = view.IdentityConfirmed,
                localIdentityBlocked = view.LocalIdentityBlocked,
                handle = state == "identified" ? view.Handle : null, match = "unknown",
                channel, selection = "manual", channels = new[] { "LIVE", channel }.Distinct().ToArray(),
                verifiedChannels = Array.Empty<string>(),
                session = GameLogRuntime.SessionPayload(view.LocalSession, state == "identified")
            }), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is LocalFirstUseException or IOException or UnauthorizedAccessException or
            BridgeProtocolException or InvalidOperationException or ArgumentException or NotSupportedException)
        { return Error("unavailable"); }
    }
}
