namespace StarBridge.HostRuntime.Account;

using StarBridge.NativeBridge;
using System.Text.Json;
using System.Text.Json.Nodes;

internal sealed partial class AccountBridgeDispatcher
{
    private Task<AccountBridgeDispatchResult>? TryDispatchActivities(BridgeEnvelope request, CancellationToken token)
    {
        if (AccountBridgeRuntime.IsActivityMethod(request.Name)) return DispatchActivitiesAsync(request, token);
        return request.Name is AccountBridgeRequestNames.ReadNotificationInbox or AccountBridgeRequestNames.MarkNotificationInboxRead &&
            _host is ScmAccountBridgeHost { HasAttachedActivities: true } host
                ? DispatchMountedInboxAsync(request, host, token) : null;
    }

    private async Task<AccountBridgeDispatchResult> DispatchMountedInboxAsync(BridgeEnvelope request,
        ScmAccountBridgeHost host, CancellationToken token)
    {
        var concurrentRead = IsIndependentRead(request.Name) && (_host.SupportsConcurrentReads ||
            (IsResourceRead(request.Name) && _host is IAccountBridgeConcurrentResourceReads { SupportsConcurrentResourceReads: true }));
        bool drainEvents;
        lock (_eventGate) drainEvents = _pendingEvents.Count > 0;
        await using var lease = await _dispatchGate.EnterAsync(Access(request.Name, concurrentRead, drainEvents), token);
        try
        {
            BeginDispatchEventCollection();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.MessageType != BridgeMessageTypes.Request)
                throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Account dispatcher only accepts requests.");
            RequireSchemaVersion(request.Payload, AccountBridgeSchema.Version);
            if (request.SessionGeneration != _host.Generation)
                throw new BridgeStaleGenerationException(request.SessionGeneration, _host.Generation);
            BridgeEnvelopeValidator.RequireAccountContext(request.Name, request.AccountContext);

            var response = await host.DispatchActivityInboxAsync(request, RequireCurrentContext(request), token);
            if (concurrentRead && request.SessionGeneration != _host.Generation)
                throw new BridgeStaleGenerationException(request.SessionGeneration, _host.Generation);
            return Result(response);
        }
        catch (AccountBridgeHostException error)
        { return Result(BridgeEnvelope.ErrorResponse(request, new(error.Code, "Account operation failed.", error.Retryable))); }
        catch (BridgeProtocolException error)
        { return Result(BridgeEnvelope.ErrorResponse(request, new(error.Code, "Bridge request was rejected."))); }
        catch (OperationCanceledException)
        { return Result(BridgeEnvelope.CancelledResponse(request)); }
        catch (Auth.ScmRefreshTemporarilyUnavailableException)
        { return Result(BridgeEnvelope.ErrorResponse(request, new(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, "Session is temporarily unavailable.", true))); }
        catch (Exception)
        { return Result(BridgeEnvelope.ErrorResponse(request, new(BridgeErrorCodes.HostError, "Account operation failed."))); }
    }

    private void PublishActivityBridgeEvent(string name, long generation, object payload, ActivityResponseDelivery delivery)
    {
        BridgeEnvelope envelope;
        Action<BridgeEnvelope>? publish = null;
        lock (_eventGate)
        {
            if (_disposed || generation != _host.Generation) return;
            envelope = ActivityResponseDelivery.Bind(BridgeEnvelope.Event(name, generation, ++_eventSequence, payload), delivery);
            if (_activeDispatches > 0) _pendingEvents.Add(envelope);
            else publish = EventReady;
        }
        if (publish is not null)
            foreach (Action<BridgeEnvelope> subscriber in publish.GetInvocationList())
                try { subscriber(envelope); } catch { /* Publishing cannot interrupt activity retirement. */ }
    }

    private async Task<AccountBridgeDispatchResult> DispatchActivitiesAsync(BridgeEnvelope request, CancellationToken token)
    {
        var host = _host as ScmAccountBridgeHost;
        if (host is not null) host.ActivityBridgeEvent = PublishActivityBridgeEvent;
        var scopeControl = request.Name == ActivityBridgeRequestNames.SetOrganizationActivitiesScope;
        var capture = scopeControl ? null : host?.CaptureActivitiesResponseScope(request);
        var result = await ExecuteActivityRequestAsync(request, host, token).ConfigureAwait(false);
        if (result.Response.Error?.Code is "activities.upgradeRequired" or "activities.unauthenticated" or
            "ACTIVITIES_UNAUTHENTICATED" or "communities.identityUnavailable" or
            "activities.unavailable" or "ACTIVITIES_UNAVAILABLE")
            return capture is null ? result : result with { Response = capture(result.Response).Delivery.Stamp(result.Response) };
        if (!scopeControl)
        {
            var (response, activity) = capture is null ? (result.Response, null) : capture(result.Response);
            if (activity is not null) response = activity.Stamp(response);
            response = LimitActivityResponseFrame(request, response, activity);
            return result with { Response = activity is null ? response : ActivityResponseDelivery.Bind(response, activity) };
        }
        var delivery = host?.CaptureActivityScopeControl(request, result.Response);
        return delivery is null ? result : result with { Response = ActivityResponseDelivery.Bind(delivery.Stamp(result.Response), delivery) };
    }

    private static BridgeEnvelope LimitActivityResponseFrame(BridgeEnvelope request, BridgeEnvelope response,
        ActivityResponseDelivery? delivery)
    {
        if (response.Status != BridgeResponseStatuses.Ok) return response;
        var isRead = request.Name == ActivityBridgeRequestNames.ReadOrganizationActivities;
        // Poll and event write receipts carry their optional refresh under "activities".
        var hasRefresh = response.Payload.ValueKind == JsonValueKind.Object &&
            response.Payload.TryGetProperty("activities", out var refresh) && refresh.ValueKind == JsonValueKind.Object;
        // Measure the stamped envelope with the wire codec's JSON options before sending it.
        if ((!isRead && !hasRefresh) ||
            JsonSerializer.SerializeToUtf8Bytes(response, BridgeProtocol.JsonOptions).Length <= BridgeProtocol.MaximumFrameBytes)
            return response;

        const string unavailable = "activities.unavailable";
        if (isRead)
        {
            var error = BridgeEnvelope.ErrorResponse(request,
                new(unavailable, "Activity response exceeds the bridge frame limit.", Retryable: true));
            return delivery is null ? error : delivery.Stamp(error);
        }

        // The write has already committed. Keep the receipt and let the client refresh separately.
        var payload = JsonObject.Create(response.Payload)!;
        payload.Remove("activities");
        payload["refreshError"] = unavailable;
        return response with { Payload = BridgePayload.From(payload) };
    }

    private async Task<AccountBridgeDispatchResult> ExecuteActivityRequestAsync(BridgeEnvelope request, ScmAccountBridgeHost? host, CancellationToken token)
    {
        // These operations own their lifetime checks and must not postpone a
        // writer's response-before-events delivery.
        try {
            ObjectDisposedException.ThrowIf(_disposed, this);
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.MessageType != BridgeMessageTypes.Request)
                throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Account dispatcher only accepts requests.");
            RequireSchemaVersion(request.Payload, AccountBridgeSchema.Version);
            if (request.SessionGeneration != _host.Generation)
                throw new BridgeStaleGenerationException(request.SessionGeneration, _host.Generation);
            BridgeEnvelopeValidator.RequireAccountContext(request.Name, request.AccountContext);
            var response = await DispatchActivityCommandAsync(request,
                host ?? throw new AccountBridgeHostException("activities.unavailable"), token);
            if (request.SessionGeneration != _host.Generation)
                throw new BridgeStaleGenerationException(request.SessionGeneration, _host.Generation);
            return new(response, []);
        }
        catch (AccountBridgeHostException error) {
            var response = BridgeEnvelope.ErrorResponse(request, new(error.Code, "Account operation failed.", error.Retryable));
            var details = ActivityBridgeErrors.ReadDetails(error);
            if (details is { OperationId: not null } or { RetryAfterSeconds: not null } or { PermissionsReadBack: not null })
                response = response with { Payload = JsonSerializer.SerializeToElement(new
                {
                    schemaVersion = 1, operationId = details.OperationId, retryAfterSeconds = details.RetryAfterSeconds,
                    activityPermissions = details.PermissionsReadBack
                }) };
            return new(response, []);
        }
        catch (BridgeProtocolException error) {
            return new(BridgeEnvelope.ErrorResponse(request, new(error.Code, "Bridge request was rejected.")), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Auth.ScmRefreshTemporarilyUnavailableException) { return new(BridgeEnvelope.ErrorResponse(request, new(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, "Session is temporarily unavailable.", true)), []); }
        catch (Exception) { return new(BridgeEnvelope.ErrorResponse(request, new(BridgeErrorCodes.HostError, "Account operation failed.")), []); }
    }

    private async Task<BridgeEnvelope> DispatchActivityCommandAsync(BridgeEnvelope request, ScmAccountBridgeHost host, CancellationToken cancellationToken) =>
        request.Name switch
        {
            ActivityBridgeRequestNames.SetOrganizationActivitiesScope =>
                BridgeEnvelope.Response(request, host.SetOrganizationActivitiesScope(
                    RequireCurrentContext(request), request.SessionGeneration, request.Payload)),
            ActivityBridgeRequestNames.ReadOrganizationActivities =>
                BridgeEnvelope.Response(request, await host.ReadOrganizationActivitiesAsync(
                    RequireCurrentContext(request), request.Payload, cancellationToken)),
            ActivityBridgeRequestNames.CreateActivityPoll or ActivityBridgeRequestNames.SubmitActivityBallot or
                ActivityBridgeRequestNames.EndActivityPoll or ActivityBridgeRequestNames.DeleteActivityPoll =>
                BridgeEnvelope.Response(request, await host.WriteActivityPollAsync(RequireCurrentContext(request), request.Payload,
                    request.Name switch
                    {
                        ActivityBridgeRequestNames.CreateActivityPoll => "create",
                        ActivityBridgeRequestNames.SubmitActivityBallot => "ballot",
                        ActivityBridgeRequestNames.EndActivityPoll => "end",
                        _ => "delete"
                    }, cancellationToken)),
            ActivityBridgeRequestNames.CreateActivityEvent or ActivityBridgeRequestNames.SignupActivityEvent or
                ActivityBridgeRequestNames.UpdateActivityEvent or ActivityBridgeRequestNames.CancelActivityEvent or
                ActivityBridgeRequestNames.DeleteActivityEvent =>
                BridgeEnvelope.Response(request, await host.WriteActivityEventAsync(RequireCurrentContext(request), request.Payload,
                    request.Name switch
                    {
                        ActivityBridgeRequestNames.CreateActivityEvent => "create",
                        ActivityBridgeRequestNames.SignupActivityEvent => "signup",
                        ActivityBridgeRequestNames.UpdateActivityEvent => "update",
                        ActivityBridgeRequestNames.CancelActivityEvent => "cancel",
                        _ => "delete"
                    }, cancellationToken)),
            ActivityBridgeRequestNames.ReadActivityReminder or ActivityBridgeRequestNames.SetActivityReminder =>
                BridgeEnvelope.Response(request, await host.ActivityReminderAsync(RequireCurrentContext(request), request.Payload,
                    request.Name == ActivityBridgeRequestNames.SetActivityReminder, cancellationToken)),
            ActivityBridgeRequestNames.ResolveActivityNotification =>
                BridgeEnvelope.Response(request, await host.ResolveActivityNotificationAsync(
                    RequireCurrentContext(request), request.Payload, cancellationToken)),
            ActivityBridgeRequestNames.ReadCommunityActivityPermissions =>
                BridgeEnvelope.Response(request, await host.ReadCommunityActivityPermissionsAsync(
                    RequireCurrentContext(request), request.Payload, cancellationToken)),
            ActivityBridgeRequestNames.SaveCommunityActivityPermissions =>
                BridgeEnvelope.Response(request, await host.SaveCommunityActivityPermissionsAsync(
                    RequireCurrentContext(request), request.Payload, cancellationToken)),
            _ => throw new InvalidOperationException("Unsupported activity method.")
        };
}
