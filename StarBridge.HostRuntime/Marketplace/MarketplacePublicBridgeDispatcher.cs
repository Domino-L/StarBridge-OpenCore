using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Marketplace;

internal sealed record MarketplacePublicRead(string Operation, long Id, string Keyword, long Category,
    int Side, int Page, string Language, JsonElement Options)
{
    internal static MarketplacePublicRead? Parse(JsonElement body)
    {
        if (body.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "operation" or "id" or "keyword" or "category" or "side" or "page" or "language" or "options")))
            return null;
        var operation = body.GetProperty("operation").GetString() ?? "";
        var keyword = body.TryGetProperty("keyword", out var k) ? k.GetString() ?? "" : "";
        var language = body.TryGetProperty("language", out var lang) ? lang.GetString() : "CN";
        long Numeric(string key, long fallback) => body.TryGetProperty(key, out var v) ? v.GetInt64() : fallback;
        var id = Numeric("id", 0); var category = Numeric("category", 0);
        var side = Numeric("side", 1); var page = Numeric("page", 1);
        // side 3 = every listing type, only for the hall's latest listings (user 10-29: the filter can be cleared).
        if (language is not ("CN" or "EN") || id < 0 || category < 0 || side is < 0 or > 3 || side == 3 && operation != "latest" ||
            page is < 1 or > 10000 ||
            keyword.Length > 100 || keyword.Any(char.IsControl) ||
            operation is not ("reputation" or "categories" or "trending" or "latest" or "search" or "hotWords" or "item" or "offers" or "trend" or "acquisition" or "blueprints" or "attachments" or "marketItems" or "marketOrders" or "locations" or "timezones" or "categoryListings" or "bestPrices" or "qualityTiers" or "order") ||
            operation is "item" or "offers" or "trend" or "acquisition" or "blueprints" or "attachments" && id <= 0 ||
            operation == "order" && string.IsNullOrWhiteSpace(keyword) ||
            operation == "offers" && side > 1)
            return null;
        var options = body.TryGetProperty("options", out var supplied) ? supplied : default;
        if (options.ValueKind != JsonValueKind.Undefined)
        {
            if (operation == "search")
            {
                // Picking an item to trade: the one option, with its one value.
                if (options.ValueKind != JsonValueKind.Object || options.EnumerateObject().Count() != 1 ||
                    !options.TryGetProperty("scope", out var scope) || scope.ValueKind != JsonValueKind.String ||
                    scope.GetString() != "TRADABLE") return null;
            }
            else if (operation is not ("marketItems" or "marketOrders" or "offers")) return null;
            else ScmMarketplaceReader.BrowseOptions(options);
        }
        return new(operation, id, keyword, category, (int)side, (int)page, language!, options);
    }

    internal Task<object> ExecuteAsync(ScmMarketplaceReader reader, CancellationToken token,
        Func<JsonElement, string?>? traderReference = null) =>
        reader.ReadAsync(Operation, Id, Keyword, Category, Side, Page, token, Language, Options, traderReference);
}

public sealed class MarketplacePublicBridgeDispatcher(Uri baseUri, DeviceNetworkAdmission network,
    Func<long> generation, IBridgeRequestDispatcher account, Func<bool> hasAccount,
    HttpMessageHandler? handler = null) : IBridgeRequestDispatcher
{
    public const string Capability = "marketplace.read";
    private readonly ScmMarketplaceReader _reader = new(baseUri, handler);
    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        BridgeDispatchBatch Error(string code) => new(BridgeEnvelope.ErrorResponse(request,
            new(code, "Marketplace read is unavailable.", true)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var current = generation();
            if (request.Name != Capability || request.MessageType != BridgeMessageTypes.Request ||
                current < 0 || request.SessionGeneration != current)
                return Error("marketplace.context_changed");
            var body = request.Payload;
            if (body.ValueKind != JsonValueKind.Object || body.GetRawText().Length > 32768 ||
                body.GetProperty("schemaVersion").GetInt32() != 1 ||
                body.EnumerateObject().Select(p => p.Name).Distinct().Count() != body.EnumerateObject().Count() ||
                MarketplacePublicRead.Parse(body) is not { } read)
                return Error("marketplace.invalid_request");
            using var work = network.Enter(token);
            if (work is null) return Error("marketplace.offline");
            work.RequireCurrent();
            // Existing signed-in rows receive opaque account-owned trader references.
            // Their SCM data reader remains anonymous. Reputation is account-owned.
            if (hasAccount() && read.Operation is "reputation" or "latest" or "offers" or "marketOrders" or "order")
            {
                var result = await account.DispatchAsync(request, work.Token).ConfigureAwait(false);
                work.RequireCurrent();
                return result;
            }
            if (request.AccountContext is not null) return Error("marketplace.context_changed");
            var data = read.Operation == "reputation"
                ? new { schemaVersion = 1, readAt = DateTimeOffset.UtcNow, data = new { point = (long?)null } }
                : await read.ExecuteAsync(_reader, work.Token).ConfigureAwait(false);
            work.RequireCurrent();
            return generation() == current ? new(BridgeEnvelope.Response(request, data), []) : Error("marketplace.context_changed");
        }
        catch (OperationCanceledException)
        { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or
            FormatException or ArgumentException or OverflowException or BridgeProtocolException)
        { return Error("marketplace.invalid_request"); }
        catch (Exception error) when (error is HttpRequestException or IOException or Auth.ScmApiAuthenticationException or
            Auth.ScmApiForbiddenException or Auth.ScmApiUnavailableException or Auth.ScmApiProtocolException)
        { return Error("marketplace.unavailable"); }
    }

    public void Dispose() => _reader.Dispose();
}
