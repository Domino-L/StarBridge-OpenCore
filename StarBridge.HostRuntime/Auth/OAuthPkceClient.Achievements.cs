using System.Net.Http.Json;
using StarBridge.HostRuntime.Achievements;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal Task<(bool Result, ScmOAuthSession ActiveSession)> TriggerScmAchievementsAsync(ScmOAuthSession session, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null) =>
        SendResourceRequestAsync(session, async (active, ct) => {
            if (!active.Capabilities.Contains("profile.read", StringComparer.Ordinal))
                throw new Account.AccountBridgeHostException("scmAchievements.not_allowed");
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(options.ResourceServerBaseUri, "app-api/member/user/get"));
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var envelope = await ReadMarketplaceEnvelopeAsync(response, "scm-achievements-trigger", ct);
            if (!envelope.TryGetProperty("code", out var code) || code.GetInt32() != 0)
                throw new ScmApiProtocolException("SCM achievement trigger rejected.");
            return true;
        }, token, sessionReady);
    internal async Task<(ScmAchievementCatalog Result, ScmOAuthSession ActiveSession)> ReadScmAchievementsAsync(
        ScmOAuthSession session, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        var result = await ReadAccountResourceAsync<ScmAchievementCatalog>(session, options.ScmAchievementsEndpoint,
            session.CorrelationId ?? Guid.NewGuid().ToString("N"), "scm-achievements-read", token, maximumResponseBytes: 1500000, sessionReady: sessionReady);
        result.Result.Validate(); return result;
    }
    internal async Task<(AchievementSnapshot Result, ScmOAuthSession ActiveSession)> ReadAchievementsAsync(
        ScmOAuthSession session, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        var result = await ReadAccountResourceAsync<AchievementSnapshot>(session, options.AchievementsEndpoint,
            session.CorrelationId ?? Guid.NewGuid().ToString("N"), "achievements-read", token, sessionReady: sessionReady,
            requireCompleteResponse: true);
        var snapshot = result.Result.WithContractProgress();
        snapshot.Validate(); return (snapshot, result.ActiveSession);
    }
    internal async Task<(AchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveFirstEntryAsync(
        ScmOAuthSession session, FirstEntryObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid game entry evidence.");
        // This endpoint is idempotent under (authenticated issuer, subject, achievement id).
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri + "/observations/first-entry"))
            { Content = JsonContent.Create(observation) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<AchievementReceipt>(response, "Game entry observation", ct);
            receipt.Snapshot.Validate();
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(AchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveCrashAsync(
        ScmOAuthSession session, CrashObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid collision evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/fatal-collision"))
            { Content = JsonContent.Create(new { observation.SchemaVersion, observation.HandleHash, observation.Evidence }) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<AchievementReceipt>(response, "Fatal collision observation", ct);
            CrashObservation.ValidateReceipt(receipt);
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(AchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveEscapeAsync(
        ScmOAuthSession session, EscapeObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid escape evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/narrow-escape"))
            { Content = JsonContent.Create(new { observation.SchemaVersion, observation.HandleHash, observation.Evidence }) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<AchievementReceipt>(response, "Narrow escape observation", ct);
            EscapeObservation.ValidateReceipt(receipt);
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(AchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveCollectionAsync(
        ScmOAuthSession session, CollectionObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid collection evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/" + observation.Endpoint))
            { Content = JsonContent.Create(observation) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<AchievementReceipt>(response, "Collection observation", ct);
            observation.ValidateReceipt(receipt);
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(AchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveFirstDeathAsync(
        ScmOAuthSession session, FirstDeathObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid first death evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/first-death"))
            { Content = JsonContent.Create(new { observation.SchemaVersion, observation.HandleHash, observation.Evidence }) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<AchievementReceipt>(response, "First death observation", ct);
            FirstDeathObservation.ValidateReceipt(receipt);
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(AchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveLastDrinkAsync(
        ScmOAuthSession session, LastDrinkObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null,
        Func<bool>? allowed = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid last drink evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            // Last look before the wire: waiting for the session or a token refresh can take a while.
            if (allowed?.Invoke() == false) throw new OperationCanceledException("Switched off.");
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/last-drink"))
            { Content = JsonContent.Create(new { observation.SchemaVersion, observation.HandleHash, observation.Evidence }) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<AchievementReceipt>(response, "Last drink observation", ct);
            LastDrinkObservation.ValidateReceipt(receipt);
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(CollectionItemsReceipt Result, ScmOAuthSession ActiveSession)> ObserveCollectionItemsAsync(
        ScmOAuthSession session, CollectionItemsObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid collection item evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/collection-items"))
            { Content = JsonContent.Create(new { observation.SchemaVersion, observation.HandleHash, observation.Evidence, observation.Classes }) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<CollectionItemsReceipt>(response, "Collection item observation", ct);
            receipt.Validate(observation);
            return receipt;
        }, token, sessionReady);
    }
    internal async Task<(CityAchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveCityAsync(
        ScmOAuthSession session, CityObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid city evidence.");
        // Keep parser names in the durable outbox; only the Java wire contract uses these values.
        var evidence = observation.Evidence switch {
            "RequestLocationInventory" => "inventory",
            "PLAYER_LOCATION" => "explicit",
            _ => throw new ArgumentException("Invalid city evidence.")
        };
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri.TrimEnd('/') + "/observations/city"))
            { Content = JsonContent.Create(new { observation.SchemaVersion, observation.HandleHash, observation.City, evidence }) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<CityAchievementReceipt>(response, "City arrival observation", ct);
            receipt.Validate(); return receipt;
        }, token, sessionReady);
    }
    internal async Task<(HangarAchievementReceipt Result, ScmOAuthSession ActiveSession)> ObserveHangarAchievementsAsync(
        ScmOAuthSession session, HangarAchievementObservation observation, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null)
    {
        if (!observation.IsValid) throw new ArgumentException("Invalid hangar evidence.");
        return await SendResourceRequestAsync(session, async (active, ct) => {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(options.AchievementsEndpoint.AbsoluteUri + "/observations/hangar"))
            { Content = JsonContent.Create(observation) };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
            var receipt = await scmHttpClient.ReadJsonAsync<HangarAchievementReceipt>(response, "Hangar milestone observation", ct);
            receipt.Validate(); return receipt;
        }, token, sessionReady);
    }
}
