using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal Task<(JsonElement Result, ScmOAuthSession ActiveSession)> SendPointsAsync(
        ScmOAuthSession session, PointsRequest call, CancellationToken token, Action<ScmOAuthSession> sessionReady)
    {
        var postAttempts = 0;
        // A 401 stops at authorization before the ledger runs. The shared recovery path
        // may send once more with the unchanged call. Hong Kong V35 (4dfa65f) deduplicates
        // redemption by account and requestId, returning the original redemption and balance with 201.
        return SendResourceRequestAsync(session, async (active, ct) =>
        {
            // Shared recovery can also retry a superseded session. Cap points writes at two sends.
            if (call.IsWrite && active.Capabilities.Contains(call.Scope, StringComparer.Ordinal) && ++postAttempts > 2)
                throw new AccountBridgeHostException("points.unavailable", retryable: true);
            return await SendPointsOnceAsync(active, call, ct).ConfigureAwait(false);
        }, token, sessionReady);
    }

    internal Task<JsonElement> ReadPointsOwnershipOnceAsync(ScmOAuthSession session, CancellationToken token) =>
        SendPointsOnceAsync(session, new(PointsReadOwned), token);

    private async Task<JsonElement> SendPointsOnceAsync(ScmOAuthSession session, PointsRequest call, CancellationToken token)
    {
        if (!session.Capabilities.Contains(call.Scope, StringComparer.Ordinal))
            throw new ScmApiForbiddenException("Points authorization scope is missing.");

        using var request = new HttpRequestMessage(call.IsWrite ? HttpMethod.Post : HttpMethod.Get,
            new Uri(options.ResourceServerBaseUri, call.RelativePath));
        if (call.Redemption is { } redemption)
            request.Content = JsonContent.Create(redemption);
        using var response = await scmHttpClient.SendAsync(request, session.AccessToken, token,
            completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
        return await ReadPointsResponseAsync(response, call.Name, token).ConfigureAwait(false);
    }

    private static async Task<JsonElement> ReadPointsResponseAsync(
        HttpResponseMessage response, string name, CancellationToken token)
    {
        var status = response.StatusCode;
        switch (status)
        {
            case HttpStatusCode.Unauthorized:
                throw new ScmApiAuthenticationException("Points authorization rejected.");
            case HttpStatusCode.Forbidden:
                throw new ScmApiForbiddenException("Points authorization forbidden.");
            case HttpStatusCode.NotFound:
                return JsonSerializer.SerializeToElement(new { schemaVersion = 1, state = "notLive" });
            case HttpStatusCode.ServiceUnavailable when name == PointsSyncScm:
                throw new AccountBridgeHostException("points.scm_unavailable", retryable: true);
            case HttpStatusCode.TooManyRequests or >= HttpStatusCode.InternalServerError and <= (HttpStatusCode)599:
                throw new AccountBridgeHostException("points.unavailable", retryable: true);
            case HttpStatusCode.OK or HttpStatusCode.Created:
            case HttpStatusCode.Conflict when name == PointsRedeem:
                break;
            default:
                throw new AccountBridgeHostException("points.invalid");
        }

        using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
            response.Content, token, 128 * 1024).ConfigureAwait(false);
        var root = document.RootElement;
        if (status == HttpStatusCode.Conflict)
        {
            var code = PointsField(root, "code", JsonValueKind.String).GetString();
            if (code is not ("insufficient" or "price_changed" or "already_owned" or "gift_unavailable" or
                "limit_reached" or "backfill_pending"))
                throw new JsonException("Unknown points rejection.");
            return JsonSerializer.SerializeToElement(new { schemaVersion = 1, rejected = code });
        }

        // The Java redemption DTO is unversioned. The bridge always adds its version.
        if ((name != PointsRedeem || root.ValueKind == JsonValueKind.Object && root.TryGetProperty("schemaVersion", out _)) &&
            PointsField(root, "schemaVersion", JsonValueKind.Number).GetInt64() != 1)
            throw new JsonException("Unknown points schema.");

        var fields = name switch
        {
            PointsReadSummary => ProjectPoints(root, integers: ["balance", "earnedTotal", "spentTotal"],
                optionalIntegers: ["drawThisMonth"]),
            PointsReadCatalog or PointsReadOwned or PointsReadEntries => ProjectPoints(root),
            PointsRedeem => ProjectPoints(root, integers: ["price", "balance"], strings: ["itemId"],
                optionalIntegers: ["redemptionId"]),
            PointsSyncScm => ProjectPoints(root, integers: ["balance"], strings: ["state"], booleans: ["cached"]),
            _ => throw new JsonException("Unknown points response.")
        };
        fields["schemaVersion"] = 1;
        switch (name)
        {
            case PointsReadSummary:
                fields["backfill"] = ProjectPoints(PointsField(root, "backfill", JsonValueKind.Object),
                    strings: ["own", "scm"]);
                fields["scmSync"] = ProjectPoints(PointsField(root, "scmSync", JsonValueKind.Object),
                    strings: ["state"], optionalStrings: ["lastAtUtc"]);
                break;
            case PointsReadCatalog:
                fields["quality"] = PointsNumericMap(root, "quality");
                fields["milestones"] = PointsNumericMap(root, "milestones");
                fields["items"] = PointsRows(root, "items", ProjectCatalogItem);
                if (root.TryGetProperty("bundles", out _))
                {
                    var bundles = PointsField(root, "bundles", JsonValueKind.Object);
                    foreach (var bundle in bundles.EnumerateObject())
                        if (bundle.Value.ValueKind != JsonValueKind.Array ||
                            bundle.Value.EnumerateArray().Any(item => item.ValueKind != JsonValueKind.String))
                            throw new JsonException("Invalid points bundle.");
                    fields["bundles"] = bundles;
                }
                if (root.TryGetProperty("bundleDiscount", out _))
                {
                    var discount = PointsField(root, "bundleDiscount", JsonValueKind.Number);
                    if (!discount.TryGetInt64(out var amount) || amount < 0)
                        throw new JsonException("Invalid points bundle discount.");
                    fields["bundleDiscount"] = discount;
                }
                if (root.TryGetProperty("drawRules", out var rules))
                    fields["drawRules"] = ProjectDrawRules(rules);
                break;
            case PointsReadOwned:
                fields["items"] = PointsRows(root, "items", item => ProjectPoints(item,
                    integers: ["quantity"], strings: ["itemId", "source", "acquiredAtUtc"],
                    optionalIntegers: ["free", "max", "total"]));
                break;
            case PointsReadEntries:
                fields["entries"] = PointsRows(root, "entries", entry => ProjectPoints(entry,
                    integers: ["entryId", "delta", "balanceAfter"], strings: ["kind", "sourceKey", "createdAtUtc"],
                    optionalStrings: ["itemId"]));
                CopyPointsField(root, fields, "nextBefore", JsonValueKind.Number, optional: true);
                break;
            case PointsSyncScm:
                if (status != HttpStatusCode.OK || ((JsonElement)fields["state"]).GetString() != "ok")
                    throw new JsonException("Invalid points SCM sync response.");
                fields["granted"] = PointsRows(root, "granted",
                    grant => ProjectPoints(grant, integers: ["delta"], strings: ["sourceKey"]));
                break;
        }
        if (fields.TryGetValue("balance", out var balance) && ((JsonElement)balance).GetInt64() < 0)
            throw new JsonException("Negative points balance.");
        return JsonSerializer.SerializeToElement(fields);
    }

    private static Dictionary<string, object> ProjectCatalogItem(JsonElement item)
    {
        var fields = ProjectPoints(item, strings: ["id", "kind"], booleans: ["default", "showcase"],
            optionalIntegers: ["price", "regularPrice", "free", "max"], optionalStrings: ["pricePeriod", "showcaseKind"]);
        foreach (var name in new[] { "discountEndsAt", "discountLabelKey" })
            if (item.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String)
                fields[name] = value;
        if (item.TryGetProperty("motion", out _))
            fields["motion"] = PointsField(item, "motion", JsonValueKind.String);
        if (item.TryGetProperty("priceSteps", out _))
            fields["priceSteps"] = PointsRows(item, "priceSteps",
                step => ProjectPoints(step, integers: ["from", "to", "price"]));
        // Background sets: their pictures, whether the caller has the whole set, and what lowers the price.
        if (item.TryGetProperty("wallpapers", out var wallpapers) && IsStringArray(wallpapers))
            fields["wallpapers"] = wallpapers;
        if (item.TryGetProperty("owned", out var owned) && owned.ValueKind is JsonValueKind.True or JsonValueKind.False)
            fields["owned"] = owned;
        if (item.TryGetProperty("discountCondition", out var condition) && condition.ValueKind == JsonValueKind.Object)
        {
            var projected = ProjectPoints(condition, integers: ["rate"], strings: ["kind"], booleans: ["met"]);
            var ids = PointsField(condition, "ids", JsonValueKind.Array);
            if (!IsStringArray(ids)) throw new JsonException("Invalid points discount condition.");
            projected["ids"] = ids;
            fields["discountCondition"] = projected;
        }
        return fields;
    }

    private static bool IsStringArray(JsonElement value) => value.ValueKind == JsonValueKind.Array &&
        value.EnumerateArray().All(entry => entry.ValueKind == JsonValueKind.String);

    private static Dictionary<string, object> ProjectDrawRules(JsonElement rules)
    {
        var fields = ProjectPoints(rules, integers: ["rule", "draw7Bonus"]);
        fields["base"] = PointsNumericMap(rules, "base");
        var multipliers = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var entry in PointsField(rules, "multipliers", JsonValueKind.Object).EnumerateObject())
        {
            if (entry.Value.ValueKind != JsonValueKind.Array || entry.Value.GetArrayLength() != 2 ||
                entry.Value.EnumerateArray().Any(value => value.ValueKind != JsonValueKind.Number))
                throw new JsonException("Invalid points multiplier.");
            multipliers[entry.Name] = entry.Value;
        }
        fields["multipliers"] = multipliers;
        var highlight = PointsField(rules, "highlight", JsonValueKind.Array);
        if (highlight.EnumerateArray().Any(value => value.ValueKind != JsonValueKind.String))
            throw new JsonException("Invalid points highlight.");
        fields["highlight"] = highlight;
        return fields;
    }

    private static Dictionary<string, JsonElement> PointsNumericMap(JsonElement root, string name)
    {
        var map = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var entry in PointsField(root, name, JsonValueKind.Object).EnumerateObject())
        {
            if (entry.Value.ValueKind != JsonValueKind.Number || !entry.Value.TryGetInt64(out _))
                throw new JsonException("Invalid points amount.");
            map[entry.Name] = entry.Value;
        }
        return map;
    }

    private static Dictionary<string, object>[] PointsRows(JsonElement root, string name,
        Func<JsonElement, Dictionary<string, object>> project) =>
        PointsField(root, name, JsonValueKind.Array).EnumerateArray().Select(project).ToArray();

    private static Dictionary<string, object> ProjectPoints(JsonElement root,
        string[]? integers = null, string[]? strings = null, string[]? booleans = null,
        string[]? optionalIntegers = null, string[]? optionalStrings = null)
    {
        if (root.ValueKind != JsonValueKind.Object) throw new JsonException("Invalid points object.");
        var fields = new Dictionary<string, object>(StringComparer.Ordinal);
        foreach (var name in integers ?? []) CopyPointsField(root, fields, name, JsonValueKind.Number);
        foreach (var name in strings ?? []) CopyPointsField(root, fields, name, JsonValueKind.String);
        foreach (var name in booleans ?? []) CopyPointsField(root, fields, name, JsonValueKind.True);
        foreach (var name in optionalIntegers ?? []) CopyPointsField(root, fields, name, JsonValueKind.Number, optional: true);
        foreach (var name in optionalStrings ?? []) CopyPointsField(root, fields, name, JsonValueKind.String, optional: true);
        return fields;
    }

    private static void CopyPointsField(JsonElement root, Dictionary<string, object> fields,
        string name, JsonValueKind kind, bool optional = false)
    {
        if (optional)
        {
            if (!root.TryGetProperty(name, out var value)) return;
            if (value.ValueKind == JsonValueKind.Null)
            {
                fields[name] = value;
                return;
            }
        }
        fields[name] = PointsField(root, name, kind);
    }

    private static JsonElement PointsField(JsonElement root, string name, JsonValueKind kind)
    {
        if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty(name, out var value) ||
            !(value.ValueKind == kind || kind == JsonValueKind.True && value.ValueKind == JsonValueKind.False) ||
            kind == JsonValueKind.Number && !value.TryGetInt64(out _))
            throw new JsonException("Invalid points field.");
        return value;
    }
}
