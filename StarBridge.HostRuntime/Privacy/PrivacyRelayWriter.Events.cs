using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Privacy;

internal sealed record EventSharingRemoteSnapshot(
    [property: JsonRequired] int SchemaVersion,
    [property: JsonRequired] long Revision,
    [property: JsonRequired, JsonIgnore(Condition = JsonIgnoreCondition.Never)] string? OperationId,
    [property: JsonRequired, JsonIgnore(Condition = JsonIgnoreCondition.Never)] DateTimeOffset? AppliedAt,
    [property: JsonRequired] bool PublicationEnabled,
    [property: JsonRequired, JsonIgnore(Condition = JsonIgnoreCondition.Never)] SharedEventPreferences? Settings);

internal sealed partial class PrivacyRelayWriter
{
    // Deliberately invalid v2: validation must reject this before any write.
    // Absence (not null) of basisRevision distinguishes this from a real save.
    internal async Task<string> ProbeEventWideningAsync(string bearer, CancellationToken token)
    {
        try
        {
            using var request = Request(HttpMethod.Post, _eventSettings, bearer);
            request.Content = JsonContent.Create(new { schemaVersion = 2, expectedRevision = 0,
                operationId = Guid.NewGuid().ToString("N"), publicationEnabled = false,
                settings = new SharedEventPreferences(new(false, SharedActivityEventTypes.None), []) }, options: LocalPrivacyStore.Json);
            // ResponseContentRead keeps body consumption inside HttpClient's 12 second timeout.
            using var response = await _http.SendAsync(request, token);
            if (response.StatusCode != HttpStatusCode.BadRequest) return "unknown";
            var body = await response.Content.ReadAsByteArrayAsync(token);
            if (body.Length == 0) return "serverUpgradeRequired";
            using var document = JsonDocument.Parse(body);
            return document.RootElement.ValueKind == JsonValueKind.Object &&
                document.RootElement.TryGetProperty("code", out var code) &&
                code.ValueKind == JsonValueKind.String && code.GetString() == "events.invalid_request"
                ? "available" : "unknown";
        }
        catch (Exception error) when (error is HttpRequestException or OperationCanceledException or JsonException)
        { return "unknown"; }
    }

    internal async Task<EventSharingRemoteSnapshot> ReadEventsAsync(string bearer, CancellationToken token)
    {
        using var request = Request(HttpMethod.Get, _eventSettings, bearer);
        using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
        RequireEventSuccess(response);
        try
        {
            using var document = await ReadAsync(response, token);
            return ParseEvents(document.RootElement);
        }
        catch (AccountBridgeHostException error) when (error.Code == "privacy_publication.response_invalid")
        { throw new AccountBridgeHostException("events.response_invalid"); }
        catch (JsonException)
        { throw new AccountBridgeHostException("events.response_invalid"); }
    }

    internal async Task<EventSharingRemoteSnapshot> SaveEventsAsync(string bearer, long expectedRevision,
        string operationId, bool publicationEnabled, SharedEventPreferences settings,
        Action ensureCurrent, CancellationToken token, Func<Func<CancellationToken, Task>, PositivePublicationSend>? guard = null,
        long? basisRevision = null)
    {
        if (expectedRevision < 0 || expectedRevision == long.MaxValue || !Guid.TryParseExact(operationId, "N", out _))
            throw new AccountBridgeHostException("events.invalid_request");
        if (settings is null) throw new AccountBridgeHostException("events.invalid_request");
        try { settings = settings.ValidatedCopy(); }
        catch (ArgumentException)
        { throw new AccountBridgeHostException("events.invalid_request"); }
        // Moved communities can no longer be shared with or checked. They must not keep the
        // room choice from being saved, above all not from being closed.
        if (RelayServicePolicy.Current.Migrated(Updates.RelayFeature.Organizations)) settings = settings with { Communities = [] };
        ensureCurrent();
        token.ThrowIfCancellationRequested();
        var expanding = FinalEventPublication(settings, publicationEnabled);
        var reducing = !expanding;
        if (guard is not null && expanding && expectedRevision > 0)
        {
            var saved = await ReadEventsAsync(bearer, token);
            ensureCurrent();
            if (saved.Revision - expectedRevision is 1 or 2 && MatchesEventSettings(saved, operationId, publicationEnabled, settings))
                return saved;
            if (saved.Revision != expectedRevision) throw new AccountBridgeHostException("events.conflict");
            if (saved is { PublicationEnabled: true, Settings: { } previous })
            {
                expanding = AddsEventSettings(settings, previous);
                reducing = !expanding;
                if (expanding && AddsEventSettings(previous, settings))
                {
                    var reduced = await VerifyMemberships(RetainEventSettings(settings, previous), reduce: true, token);
                    var advanceBasis = basisRevision == expectedRevision;
                    expectedRevision = (await WriteEventSettingsAsync(bearer, expectedRevision, Guid.NewGuid().ToString("N"),
                        true, reduced, ensureCurrent, token, null, basisRevision)).Revision;
                    if (advanceBasis) basisRevision = expectedRevision;
                }
            }
        }

        var sendPositive = expanding ? guard?.Invoke(VerifyDesiredMemberships) : null;
        if (sendPositive is null) await VerifyDesiredMemberships(token);
        return await WriteEventSettingsAsync(bearer, expectedRevision, operationId, publicationEnabled, settings,
            ensureCurrent, token, sendPositive, basisRevision);

        async Task VerifyDesiredMemberships(CancellationToken ct) =>
            settings = await VerifyMemberships(settings, reducing, ct);

        async Task<SharedEventPreferences> VerifyMemberships(SharedEventPreferences desired, bool reduce, CancellationToken ct)
        {
            if (desired.Communities.Length == 0) return desired;
            var memberships = await ReadEventMembershipsAsync(ct);
            // Expired membership is another withdrawal, never a veto on closing the room.
            if (reduce) return desired with { Communities = desired.Communities.Where(row => IsCurrent(row, memberships)).ToArray() };
            if (desired.Communities.Any(row => !IsCurrent(row, memberships)))
                throw new AccountBridgeHostException("membershipChanged");
            return desired;
        }

        async Task<Dictionary<string, DateTimeOffset>> ReadEventMembershipsAsync(CancellationToken ct)
        {
            try { return await ReadSharingMembershipsAsync(bearer, ct); }
            catch (AccountBridgeHostException error) when (error.Code == "communities.refreshRequired")
            { throw new AccountBridgeHostException("refreshRequired"); }
        }

        static bool IsCurrent(CommunityEventChoice row, Dictionary<string, DateTimeOffset> memberships) =>
            memberships.TryGetValue(row.Code, out var joinedAt) && joinedAt == row.JoinedAt;
    }

    internal static SharedEventPreferences RetainEventSettings(SharedEventPreferences desired, SharedEventPreferences previous)
    {
        var previousScopes = previous.Communities.ToDictionary(row => row.Code, StringComparer.OrdinalIgnoreCase);
        return new(Intersect(desired.Room, previous.Room),
            desired.Communities
                .Where(row => previousScopes.TryGetValue(row.Code, out var before) && before.JoinedAt == row.JoinedAt)
                .Select(row => row with { Choice = Intersect(row.Choice, previousScopes[row.Code].Choice) }).ToArray());

        static SharedEventChoice Intersect(SharedEventChoice desired, SharedEventChoice previous) =>
            !Adds(desired, previous) ? desired : desired with { SelectedTypes = desired.EffectiveTypes & previous.EffectiveTypes };
    }

    internal static bool AddsEventSettings(SharedEventPreferences desired, SharedEventPreferences previous) =>
        SharedEventPreferences.Widens(true, desired, true, previous);

    private static bool Adds(SharedEventChoice choice, SharedEventChoice previous) =>
        (choice.EffectiveTypes & ~previous.EffectiveTypes) != 0;

    // All writes, including membership pruning and retained intersections, use
    // Core's effective-scope semantics on the final document, never the draft.
    internal static bool FinalEventPublication(SharedEventPreferences settings, bool requested) =>
        requested && SharedEventPreferences.Widens(true, settings, false, null);

    private async Task<EventSharingRemoteSnapshot> WriteEventSettingsAsync(string bearer, long expectedRevision,
        string operationId, bool publicationEnabled, SharedEventPreferences settings,
        Action ensureCurrent, CancellationToken token, PositivePublicationSend? sendPositive, long? basisRevision)
    {
        publicationEnabled = FinalEventPublication(settings, publicationEnabled);
        if (expectedRevision == long.MaxValue) throw new AccountBridgeHostException("events.conflict");
        bool Matches(EventSharingRemoteSnapshot value) => value.Revision == expectedRevision + 1 &&
            MatchesEventSettings(value, operationId, publicationEnabled, settings);
        ensureCurrent();
        token.ThrowIfCancellationRequested();
        try
        {
            using var response = await SendVersion(2);
            ensureCurrent();
            // Only an empty 400 may use v1, and only after a fresh authoritative
            // read proves this exact CAS request cannot widen sharing.
            using var fallback = response.StatusCode == HttpStatusCode.BadRequest &&
                (await response.Content.ReadAsByteArrayAsync(token)).Length == 0 ? await SendLegacyReduction() : null;
            ensureCurrent();
            var receipt = fallback ?? response;
            RequireEventSuccess(receipt);
            using var document = await ReadAsync(receipt, token);
            var result = ParseEvents(document.RootElement);
            ensureCurrent();
            if (!Matches(result)) throw new AccountBridgeHostException("events.response_invalid");
            return result;

            async Task<HttpResponseMessage> SendLegacyReduction()
            {
                EventSharingRemoteSnapshot current;
                try
                {
                    current = await ReadEventsAsync(bearer, token);
                }
                catch (Exception error) when (error is HttpRequestException or JsonException or AccountBridgeHostException ||
                    error is OperationCanceledException && !token.IsCancellationRequested)
                { throw new AccountBridgeHostException("events.conflict"); }
                ensureCurrent();
                token.ThrowIfCancellationRequested();
                if (current.Revision != expectedRevision)
                    throw new AccountBridgeHostException("events.conflict");
                if (SharedEventPreferences.Widens(publicationEnabled, settings, current.PublicationEnabled, current.Settings))
                    throw new AccountBridgeHostException("events.server_upgrade_required");
                // Preserve operation identity and CAS; the positive-send guard runs again.
                return await SendVersion(1);
            }

            async Task<HttpResponseMessage> SendVersion(int version)
            {
                ensureCurrent();
                token.ThrowIfCancellationRequested();
                using var request = Request(HttpMethod.Post, _eventSettings, bearer);
                object body = version == 2
                    ? new { schemaVersion = 2, expectedRevision, operationId, publicationEnabled, settings, basisRevision }
                    : new { schemaVersion = 1, expectedRevision, operationId, publicationEnabled, settings };
                request.Content = JsonContent.Create(body, options: LocalPrivacyStore.Json);
                Task<HttpResponseMessage> Send() => _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
                return await (sendPositive is not null ? sendPositive(Send, token) : Send());
            }
        }
        catch (Exception error) when (error is HttpRequestException || error is OperationCanceledException && !token.IsCancellationRequested ||
            error is AccountBridgeHostException { Code: "events.response_invalid" or "privacy_publication.response_invalid" or "events.temporarily_unavailable" } || error is JsonException)
        {
            // A lost/malformed receipt gets one bounded readback,
            // never another POST. A later competing revision is not our success.
            ensureCurrent();
            token.ThrowIfCancellationRequested();
            try
            {
                var current = await ReadEventsAsync(bearer, token);
                ensureCurrent();
                if (Matches(current)) return current;
            }
            catch (Exception readError) when (readError is HttpRequestException or JsonException ||
                readError is OperationCanceledException && !token.IsCancellationRequested ||
                readError is AccountBridgeHostException { Code: "events.response_invalid" or "events.temporarily_unavailable" }) { }
            throw new AccountBridgeHostException("events.write_unconfirmed");
        }
    }

    private static bool MatchesEventSettings(EventSharingRemoteSnapshot value, string operationId, bool publicationEnabled,
        SharedEventPreferences settings) => value.OperationId == operationId && value.PublicationEnabled == publicationEnabled &&
        JsonSerializer.Serialize(value.Settings, LocalPrivacyStore.Json) == JsonSerializer.Serialize(settings, LocalPrivacyStore.Json);

    private static EventSharingRemoteSnapshot ParseEvents(JsonElement root)
    {
        try
        {
            var result = root.Deserialize<EventSharingRemoteSnapshot>(LocalPrivacyStore.Json);
            if (result is null || result.SchemaVersion != 1 || result.Revision < 0 ||
                (result.Revision == 0 ? result.OperationId is not null || result.AppliedAt is not null || result.Settings is not null || result.PublicationEnabled :
                    !Guid.TryParseExact(result.OperationId, "N", out _) || result.AppliedAt is null ||
                    result.AppliedAt <= DateTimeOffset.UnixEpoch || result.Settings is null)) throw new JsonException();
            return result with { Settings = result.Settings?.ValidatedCopy() };
        }
        catch (Exception error) when (error is JsonException or ArgumentException)
        { throw new AccountBridgeHostException("events.response_invalid"); }
    }

    private static void RequireEventSuccess(HttpResponseMessage response)
    {
        if (response.StatusCode == HttpStatusCode.OK) return;
        throw new AccountBridgeHostException(response.StatusCode switch
        {
            HttpStatusCode.NotFound or HttpStatusCode.MethodNotAllowed or HttpStatusCode.Gone => "events.unavailable",
            HttpStatusCode.Unauthorized => "events.identity_unavailable",
            HttpStatusCode.Forbidden => "events.forbidden",
            HttpStatusCode.Conflict => "events.conflict",
            HttpStatusCode.PreconditionRequired => "events.identity_required",
            HttpStatusCode.RequestTimeout or HttpStatusCode.TooManyRequests or HttpStatusCode.InternalServerError or
                HttpStatusCode.BadGateway or HttpStatusCode.ServiceUnavailable or HttpStatusCode.GatewayTimeout => "events.temporarily_unavailable",
            _ => "events.response_invalid"
        });
    }
}
