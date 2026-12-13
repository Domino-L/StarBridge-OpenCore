using System.Diagnostics;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private readonly object _dailySignDrawGate = new();
    private DailySignDrawFlight? _dailySignDraw;

    internal DailySignShipCatalog? DailySignCatalog { get; init; }

    private sealed record DailySignDrawFlight(BridgeAccountContext Owner, long Generation, Lazy<DailySignHangar?> Hangar)
    {
        internal TaskCompletionSource<DailySignReply> Completion { get; } =
            new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    // Root-lane states with no online account: answer "signedOut" without any request. Installed first-use
    // business reaches DispatchCoreAsync through its own installation lease and never passes this check.
    private bool DailySignOffline => _firstUseCandidate || RetainsFirstUseSession || _requestRetirement.IsClosed;

    private static BridgeDispatchBatch DailySignSignedOut(BridgeEnvelope request) =>
        new(BridgeEnvelope.Response(request, JsonSerializer.SerializeToElement(new Dictionary<string, object?>
        {
            ["schemaVersion"] = 1, ["status"] = "signedOut", ["errorCode"] = null, ["time"] = null, ["sign"] = null
        })), []);

    // Reached only from DispatchCoreAsync: the caller holds the request lease (root or installation) for the
    // whole call, and delivers the batch only if that lease is still current afterwards.
    private async ValueTask<BridgeDispatchBatch> DispatchDailySignAsync(BridgeEnvelope request, CancellationToken token)
    {
        Lazy<DailySignHangar?>? hangar = null;
        BridgeDispatchBatch Respond(DailySignReply reply)
        {
            var sign = reply.Sign is { } value
                ? value.EnumerateObject().ToDictionary(field => field.Name, field => (object?)field.Value, StringComparer.Ordinal)
                : null;
            if (sign is not null)
            {
                var vehicle = reply.Sign!.Value.GetProperty("vehicle");
                sign["vehicleFacts"] = vehicle.GetProperty("state").GetString() == "SELECTED" && hangar?.Value is { } local
                    ? local.Facts(vehicle.GetProperty("shipKey").GetString()!,
                        DailySignReply.Date(reply.Time!.Value, "beijingDate"),
                        DailySignReply.Instant(reply.Time.Value, "serverTime"))
                    : null;
            }
            var payload = new Dictionary<string, object?>
            {
                ["schemaVersion"] = 1, ["status"] = reply.Status, ["errorCode"] = reply.Code,
                ["time"] = reply.Time, ["sign"] = sign
            };
            if (request.Name == DailySignBridgeRequestNames.Probabilities) payload["probabilities"] = reply.Probabilities;
            return new(BridgeEnvelope.Response(request, JsonSerializer.SerializeToElement(payload)), []);
        }

        BridgeDispatchBatch Obsolete() => new(BridgeEnvelope.ErrorResponse(request,
            new("dailySign.account_changed", "Daily sign account changed.")), []);
        var owner = _host.CurrentContext;
        var generation = Generation;
        bool Current() => !_disposed && Generation == generation && _host.CurrentContext == owner;

        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.MessageType != BridgeMessageTypes.Request || !TryParseDailySignRequest(request, out var argument))
                return Respond(new("failed", "DAILY_SIGN_INVALID_REQUEST"));
            token.ThrowIfCancellationRequested();
            if (_disposed) return Obsolete();
            if (_host is not ScmAccountBridgeHost host || !host.HasDailySignSession || owner is null)
                return Respond(new("signedOut"));
            if (request.AccountContext != owner || request.SessionGeneration != generation || !Current())
                return Obsolete();

            hangar = new(() => ReadDailySignHangar(owner));
            DailySignReply reply;
            if (request.Name == DailySignBridgeRequestNames.Draw)
            {
                var (flight, run) = GetDailySignDraw(host, owner, generation, argument!, hangar, token);
                hangar = flight.Hangar;
                // The starter waits for the actual I/O to exit, not just for cancellation, so its request lease
                // keeps lane retirement pending while a /draw or /vehicle may still commit. Joiners may leave early.
                reply = run is not null
                    ? await run.ConfigureAwait(false)
                    : await flight.Completion.Task.WaitAsync(token).ConfigureAwait(false);
            }
            else
            {
                var call = request.Name switch
                {
                    DailySignBridgeRequestNames.Detail => DailySignRequest.Detail(argument!),
                    DailySignBridgeRequestNames.Probabilities => DailySignRequest.Probabilities(),
                    _ => DailySignRequest.Read()
                };
                reply = await RunDailySignAsync(host, owner, generation, () => call, hangar, token).ConfigureAwait(false);
            }

            token.ThrowIfCancellationRequested();
            if (reply.Code == "ACTIVITIES_UNAUTHENTICATED" && host.DailySignReauthorizationAt(generation))
                return Respond(reply);
            if (!Current() || !host.HasDailySignSession) return Obsolete();
            var response = Respond(reply);
            return Current() && host.HasDailySignSession ? response : Obsolete();
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        { return new(BridgeEnvelope.CancelledResponse(request), []); }
        // A shared draw started by another request was cancelled while this account is still current.
        catch (OperationCanceledException) when (Current()) { return Respond(new("unavailable")); }
        catch (Exception error) when (error is OperationCanceledException or AccountBridgeHostException)
        { return Obsolete(); }
        catch (BridgeProtocolException)
        { return Respond(new("failed", "DAILY_SIGN_INVALID_REQUEST")); }
    }

    private (DailySignDrawFlight Flight, Task<DailySignReply>? Run) GetDailySignDraw(ScmAccountBridgeHost host,
        BridgeAccountContext owner, long generation, string day, Lazy<DailySignHangar?> hangar, CancellationToken starterToken)
    {
        DailySignDrawFlight flight;
        lock (_dailySignDrawGate)
        {
            if (_dailySignDraw is { } active && active.Generation == generation && active.Owner == owner &&
                !active.Completion.Task.IsCompleted)
                return (active, null);
            _dailySignDraw = flight = new(owner, generation, hangar);
        }

        return (flight, CompleteDailySignDrawAsync());

        async Task<DailySignReply> CompleteDailySignDrawAsync()
        {
            try
            {
                var reply = await RunDailySignAsync(host, owner, generation,
                    () => DailySignRequest.Draw(day, hangar.Value?.HasLocalHangar == true),
                    hangar, starterToken).ConfigureAwait(false);
                flight.Completion.TrySetResult(reply);
                return reply;
            }
            catch (OperationCanceledException error) { flight.Completion.TrySetCanceled(error.CancellationToken); throw; }
            catch (Exception error) { flight.Completion.TrySetException(error); throw; }
            finally
            {
                lock (_dailySignDrawGate)
                    if (ReferenceEquals(_dailySignDraw, flight)) _dailySignDraw = null;
            }
        }
    }

    private async Task<DailySignReply> RunDailySignAsync(ScmAccountBridgeHost host, BridgeAccountContext owner,
        long generation, Func<DailySignRequest> request, Lazy<DailySignHangar?> hangar, CancellationToken callerToken)
    {
        // callerToken is the caller's request-lease token (root or installation lane); retiring the lane cancels it.
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(callerToken);
        var token = lifetime.Token;
        void AccountChanged(long current)
        {
            if (current == generation) return;
            try { _ = lifetime.CancelAsync(); }
            catch (ObjectDisposedException) { /* Completion won the race. */ }
        }

        Task<DailySignReply> Send(DailySignRequest call) => host.SendDailySignAsync(owner, generation, call, token);
        async Task<DailySignReply> Write(DailySignRequest call)
        {
            var reply = await Send(call).ConfigureAwait(false);
            if (reply.WriteUnknown) reply = await Send(call).ConfigureAwait(false);
            return reply;
        }

        async Task<DailySignReply> ReadCurrent(bool dayMismatch)
        {
            var current = await Send(DailySignRequest.Read()).ConfigureAwait(false);
            return dayMismatch && current.Status == "ok" ? current with { Code = "DAILY_SIGN_DAY_MISMATCH" } : current;
        }

        host.AccountChanged += AccountChanged;
        try
        {
            if (_disposed || generation != host.Generation || owner != host.CurrentContext)
                throw new AccountBridgeHostException("dailySign.account_changed");
            token.ThrowIfCancellationRequested();
            var call = request();
            var reply = call.OperationId is null
                ? await Send(call).ConfigureAwait(false) : await Write(call).ConfigureAwait(false);
            if (call.OperationId is not null && (reply.WriteUnknown || IsDayMismatch(reply)))
                reply = await ReadCurrent(IsDayMismatch(reply)).ConfigureAwait(false);

            if (reply.Sign is not { } sign || reply.Time is not { } time ||
                sign.GetProperty("vehicle").GetProperty("state").GetString() != "PENDING_LOCAL") return reply;

            var vehicle = sign.GetProperty("vehicle");
            var detail = DailySignRequest.Detail(sign.GetProperty("signId").GetString()!);
            DailySignReply resolved;
            if (DailySignReply.Instant(vehicle, "expiresAt") <= DailySignReply.Instant(time, "serverTime"))
            {
                resolved = await Send(detail).ConfigureAwait(false);
            }
            else
            {
                var tags = vehicle.GetProperty("gameplayTags").EnumerateArray().Select(tag => tag.GetString()!)
                    .ToHashSet(StringComparer.Ordinal);
                // A failed ownership read still permits catalog selection. Keep the original null
                // snapshot so the draw bit stays false and vehicleFacts stays unknown.
                var selection = hangar.Value ?? new DailySignHangar(
                    DailySignCatalog ?? DailySignShipCatalog.Bundled.Value, []);
                var shipKey = selection.Select(DailySignReply.Seed(vehicle, "localSeed"), tags);
                if (shipKey is null) return reply;
                resolved = await Write(DailySignRequest.Vehicle(sign.GetProperty("signDate").GetString()!,
                    sign.GetProperty("signId").GetString()!, shipKey)).ConfigureAwait(false);
                if (resolved.BadRequest || resolved is { Conflict: true, Code: "DAILY_SIGN_VEHICLE_CLOSED" })
                {
                    if (resolved.BadRequest) Trace.TraceWarning("Daily sign vehicle rejected; reading sign details.");
                    resolved = await Send(detail).ConfigureAwait(false);
                }
                else if (resolved.WriteUnknown || IsDayMismatch(resolved))
                {
                    // The vehicle belongs to this sign: a read-back across Beijing midnight can return another
                    // day's sign (or none), so adopt it only when it is the same sign, else ask for this one.
                    var current = await ReadCurrent(IsDayMismatch(resolved)).ConfigureAwait(false);
                    resolved = current.Sign is { } readBack && readBack.GetProperty("signId").GetString() ==
                        sign.GetProperty("signId").GetString()
                        ? current : await Send(detail).ConfigureAwait(false);
                }
            }
            return resolved.Status == "ok" && resolved.Code is null ? resolved with { Code = reply.Code } : resolved;
        }
        catch (ScmApiAuthenticationException) { return new("failed", "ACTIVITIES_UNAUTHENTICATED"); }
        catch (ScmApiForbiddenException) { return new("failed", "ACTIVITIES_SCOPE_REQUIRED"); }
        catch (ScmApiProtocolException) { return new("failed", "DAILY_SIGN_INVALID_RESPONSE"); }
        catch (Exception error) when (error is HttpRequestException or IOException or TimeoutException or ScmRefreshTemporarilyUnavailableException)
        { return new("unavailable"); }
        finally { host.AccountChanged -= AccountChanged; }
    }

    private static bool IsDayMismatch(DailySignReply reply) =>
        reply is { Conflict: true, Code: "DAILY_SIGN_DAY_MISMATCH" };

    private DailySignHangar? ReadDailySignHangar(BridgeAccountContext owner)
    {
        try
        {
            return new(DailySignCatalog ?? DailySignShipCatalog.Bundled.Value,
                _localHangarStore?.Read(owner).Ships ?? []);
        }
        catch (LocalHangarStoreException) { return null; }
    }

    private static bool TryParseDailySignRequest(BridgeEnvelope request, out string? argument)
    {
        argument = null;
        var body = request.Payload;
        if (body.ValueKind != JsonValueKind.Object || body.GetRawText().Length > 256 ||
            !body.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
            !schema.TryGetInt32(out var version) || version != 1) return false;

        var field = request.Name switch
        {
            DailySignBridgeRequestNames.Detail => "signId",
            DailySignBridgeRequestNames.Draw => "expectedDay",
            _ => null
        };
        var keys = body.EnumerateObject().Select(property => property.Name).ToArray();
        if (field is null) return keys is ["schemaVersion"];
        if (keys.Length != 2 || !body.TryGetProperty(field, out var value) || value.ValueKind != JsonValueKind.String)
            return false;
        argument = value.GetString()!;
        return field == "signId" ? DailySignReply.IsSignId(argument) : DailySignReply.TryDate(argument, out _);
    }
}
