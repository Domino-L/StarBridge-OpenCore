using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        internal Func<BridgeEnvelope, (BridgeEnvelope Response, ActivityResponseDelivery Delivery)>? CaptureActivitiesResponseScope(
            BridgeEnvelope request)
        {
            lock (_activitiesScopeGate)
            {
                if (request.AccountContext is not { } owner || !IsActivitiesOwner(owner, request.SessionGeneration)) return null;
                ActivityOrganization? organization = null;
                if (request.Name != ActivityBridgeRequestNames.ResolveActivityNotification)
                {
                    if (_activitiesScope is not { } scope ||
                        request.Payload.ValueKind != JsonValueKind.Object ||
                        !request.Payload.TryGetProperty("scopeRef", out var reference) ||
                        reference.ValueKind != JsonValueKind.String || !reference.ValueEquals(scope.Reference)) return null;
                    organization = scope.Organization;
                }

                var delivery = NewActivityDelivery(owner, request.SessionGeneration, ActivityConnectionGeneration);
                var revision = _activityAuthorityRevision;
                return response => FinishActivityResponse(request, response, delivery, revision, organization);
            }
        }

        internal (BridgeEnvelope Response, ActivityResponseDelivery Delivery) FinishInitialResponse(BridgeEnvelope request,
            BridgeEnvelope response, ActivityResponseDelivery delivery)
        {
            var scoped = NewActivityDelivery(_activitiesScope!.Owner, _activitiesScope.Generation, ActivityConnectionGeneration);
            return FinishActivityResponse(request, response, scoped.WithCurrent(delivery.IsCurrent), revision: 0,
                _activitiesScope.Organization);
        }

        private (BridgeEnvelope Response, ActivityResponseDelivery Delivery) FinishActivityResponse(BridgeEnvelope request,
            BridgeEnvelope response, ActivityResponseDelivery delivery, long revision, ActivityOrganization? organization)
        {
            var projected = ProjectedActivityOrganizations(request.Name, response, organization);
            if (projected.Length == 0) return (response, delivery);

            string? Block() => ActivityProjectionBlock(revision, projected);
            lock (_activitiesScopeGate)
            {
                if ((Block() ?? (delivery.IsCurrent() ? null : "activities.staleScope")) is { } error)
                    return (BridgeEnvelope.ErrorResponse(request, new(error, "Activity access changed.")), delivery);
                return (response, delivery.WithCurrent(() => Block() is null));
            }
        }

        private static ActivityOrganization[] ProjectedActivityOrganizations(string method, BridgeEnvelope response,
            ActivityOrganization? organization)
        {
            var payload = response.Payload;
            if (payload.ValueKind != JsonValueKind.Object) return [];
            if (payload.TryGetProperty("activities", out var refresh)) payload = refresh;
            if (payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("organizations", out var rows))
                return rows.EnumerateArray().Select(ActivityOrganization.From).ToArray();

            if (response.Status == BridgeResponseStatuses.Ok &&
                method == ActivityBridgeRequestNames.ResolveActivityNotification &&
                payload.TryGetProperty("status", out var status) && status.ValueEquals("available"))
                return [ActivityOrganization.From(payload)];

            return organization is { } target &&
                (payload.ValueKind == JsonValueKind.Object &&
                    payload.TryGetProperty("activityPermissions", out var permissions) && permissions.ValueKind == JsonValueKind.Object ||
                 response.Status == BridgeResponseStatuses.Ok &&
                    method is (ActivityBridgeRequestNames.ReadCommunityActivityPermissions or ActivityBridgeRequestNames.SaveCommunityActivityPermissions))
                ? [target] : [];
        }

        internal ActivityResponseDelivery? CaptureActivityScopeControl(BridgeEnvelope request, BridgeEnvelope response)
        {
            if (request.AccountContext is not { } owner) return null;
            lock (_activitiesScopeGate)
            {
                if (response.Status != BridgeResponseStatuses.Ok)
                    return IsActivitiesOwner(owner, request.SessionGeneration)
                        ? NewActivityDelivery(owner, request.SessionGeneration, ActivityConnectionGeneration) : null;

                var connection = response.Payload.GetProperty("connectionGeneration").GetInt64();
                var reference = response.Payload.TryGetProperty("scopeRef", out var value) ? value.GetString() : null;
                return NewActivityDelivery(owner, request.SessionGeneration, connection)
                    .WithCurrent(() => Volatile.Read(ref _activitiesScope)?.Reference == reference);
            }
        }

        private ActivityResponseDelivery NewActivityDelivery(BridgeAccountContext owner, long generation, long connection)
        {
            var selection = _activitiesSelection;
            return new(_activitiesScopeGate, connection,
                () => IsCurrentActivityRead(owner, generation, connection) && Interlocked.Read(ref _activitiesSelection) == selection, _frames);
        }
    }
}
