using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    internal ScmRouteState? RouteState { get; set; }

    private async Task<BridgeDispatchBatch> DispatchScmRouteAsync(BridgeEnvelope request, CancellationToken token)
    {
        try
        {
            token.ThrowIfCancellationRequested();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.SessionGeneration != Generation)
                throw new BridgeStaleGenerationException(request.SessionGeneration, Generation);
            if (request.AccountContext is not null || request.MessageType != BridgeMessageTypes.Request || RouteState is null)
                throw new ArgumentException();
            var save = request.Name == "account.scmRouteSave";
            var fields = request.Payload.EnumerateObject().Select(p => p.Name).ToArray();
            var hasChecking = request.Name == "account.scmRouteRead" && fields.Contains("acceptsChecking");
            var expected = save ? new[] { "schemaVersion", "mode" } :
                hasChecking ? new[] { "schemaVersion", "acceptsChecking" } : new[] { "schemaVersion" };
            if (fields.Length != expected.Length || fields.Except(expected).Any() || fields.Distinct().Count() != fields.Length ||
                request.Payload.GetProperty("schemaVersion").GetInt32() != 1)
                throw new ArgumentException();
            var scm = _host as ScmAccountBridgeHost;
            object result;
            if (save)
            {
                var mode = request.Payload.GetProperty("mode").GetString()!;
                result = scm is null ? RouteState.SaveMode(mode) : scm.SaveScmRouteMode(RouteState, mode);
            }
            else if (request.Name == AccountBridgeRequestNames.ScmRouteRedetect)
            {
                result = scm is null
                    ? await RouteState.RedetectAsync(token).ConfigureAwait(false)
                    : await scm.RedetectScmRouteAsync(RouteState, token).ConfigureAwait(false);
            }
            else if (hasChecking && request.Payload.GetProperty("acceptsChecking").GetBoolean())
            {
                var checking = RouteState.Checking;
                var state = RouteState.Inspect();
                result = BridgePayload.KeepNulls(new { state.Mode, state.Active, state.Reason, state.RestartRequired, checking });
            }
            else
            {
                result = RouteState.Inspect();
            }
            return new(BridgeEnvelope.Response(request, result, preserveRequestAccountContext: false), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (BridgeProtocolException exception)
        { return new(BridgeEnvelope.ErrorResponse(request, new(exception.Code, "Route preference request rejected.")), []); }
        catch (AccountBridgeHostException exception)
        { return new(BridgeEnvelope.ErrorResponse(request, new(exception.Code, "Route preference request rejected.", exception.Retryable)), []); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        { return new(BridgeEnvelope.ErrorResponse(request, new("scmRoute.write_failed", "Route preference could not be saved.")), []); }
        catch (Exception exception) when (exception is ArgumentException or InvalidOperationException or JsonException or FormatException or KeyNotFoundException)
        { return new(BridgeEnvelope.ErrorResponse(request, new("scmRoute.invalid_request", "Route preference request rejected.")), []); }
    }
}
