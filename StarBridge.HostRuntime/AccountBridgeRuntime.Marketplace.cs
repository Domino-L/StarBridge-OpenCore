using System.Text.Json;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private ScmMarketplaceReader? _marketplace;
    internal bool HasSignedInAccount => _host.CurrentContext is not null;
    private MarketplacePreferencesStore? _marketplacePreferences;
    private async ValueTask<BridgeDispatchBatch> DispatchMarketplaceAsync(BridgeEnvelope request, CancellationToken token)
    {
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var owner = _host.CurrentContext;
            var generation = Generation;
            if (request.MessageType != BridgeMessageTypes.Request || request.SessionGeneration != generation ||
                request.AccountContext is not null && request.AccountContext != owner || _disposed)
                return MarketError(request, "marketplace.context_changed");
            var body = request.Payload;
            if (body.ValueKind != JsonValueKind.Object || body.GetRawText().Length > 32768 ||
                body.GetProperty("schemaVersion").GetInt32() != 1 ||
                body.EnumerateObject().Select(p => p.Name).Distinct().Count() != body.EnumerateObject().Count())
                return MarketError(request, "marketplace.invalid_request");
            bool Current() => !_disposed && Generation == generation && _host.CurrentContext == owner && !token.IsCancellationRequested;
            object result;
            if (request.Name is "tradeProfile.read" or "tradeProfile.write")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                var write = request.Name == "tradeProfile.write";
                if (body.EnumerateObject().Any(p => p.Name != "schemaVersion" && !(write && p.Name == "changes")))
                    return MarketError(request, "marketplace.invalid_request");
                result = await _host.TradeProfileAsync(owner, write, write ? body.GetProperty("changes") : default, token);
            }
            else if (request.Name == "marketplace.listings")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                result = await _host.MarketplaceListingsAsync(owner, body, token);
            }
            else if (request.Name == "marketplace.chat")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                var openScm = MarketplaceTradePolicy.Text(body, "operation") == "openScm";
                using var linkWork = openScm ? DeviceNetwork.Enter(token) : null;
                if (openScm && linkWork is null) return MarketError(request, "marketplace.offline");
                using var linkDeadline = CancellationTokenSource.CreateLinkedTokenSource(token, linkWork?.Token ?? CancellationToken.None);
                linkWork?.RequireCurrent();
                result = await _host.MarketplaceChatAsync(owner, body, linkDeadline.Token);
            }
            else if (request.Name == "marketplace.contracts")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                result = await _host.MarketplaceContractsAsync(owner, body, token);
            }
            else if (request.Name == "marketplace.warehouse")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                result = await _host.MarketplaceWarehouseAsync(owner, body, token);
            }
            else if (request.Name == "marketplace.notices")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                result = await _host.MarketplaceNoticesAsync(owner, body, token);
            }
            else if (request.Name == "marketplace.records")
            {
                if (owner is null || request.AccountContext != owner) return MarketError(request, "marketplace.sign_in_required");
                result = MarketplaceTradePolicy.Text(body, "operation") == "reviews" &&
                    _host is Account.IMarketplaceTraderProfileTargets targets
                    ? await targets.ReadMarketplaceReviewsAsync(owner, generation, body, token)
                    : await _host.MarketplaceRecordsAsync(owner, body, token);
            }
            else if (request.Name == "marketplace.trade")
            {
                if (owner is null) return MarketError(request, "marketplace.sign_in_required");
                result = await _host.MarketplaceTradeAsync(owner, body, token);
            }
            else if (request.Name == "marketplace.preferences")
            {
                if (_marketplacePreferences is null || body.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "value")))
                    return MarketError(request, "marketplace.unavailable");
                if (body.TryGetProperty("value", out var value))
                {
                    result = _marketplacePreferences.Save(owner, MarketplacePreferencesStore.Parse(value), Current);
                    // The main window and the in-game menu each keep a copy: tell both it moved (signal only);
                    // they reread it locally, no SCM read.
                    _dispatcher.PublishDomainInvalidation("marketplace.preferencesChanged", generation);
                }
                else result = _marketplacePreferences.Read(owner);
            }
            else
            {
                if (_marketplace is null) return MarketError(request, "marketplace.unavailable");
                if (MarketplacePublicRead.Parse(body) is not { } read)
                    return MarketError(request, "marketplace.invalid_request");
                var traderReference = owner is not null && read.Operation is "latest" or "offers" or "marketOrders" or "order" &&
                    _host is Account.IMarketplaceTraderProfileTargets targets
                    ? await targets.PrepareMarketTraderReferencesAsync(owner, generation, token) : null;
                result = read.Operation == "reputation"
                    ? owner is null ? new { schemaVersion = 1, readAt = DateTimeOffset.UtcNow, data = new { point = (long?)null } }
                        : await _host.ReadMarketplaceReputationAsync(owner, token)
                    : await read.ExecuteAsync(_marketplace, token, traderReference);
            }
            if (!Current()) return MarketError(request, "marketplace.context_changed");
            return new(BridgeEnvelope.Response(request, result), []);
        }
        catch (Account.AccountBridgeHostException e) { return MarketError(request, e.Code, e); }
        catch (Auth.ScmApiAuthenticationException e) { return MarketError(request, "marketplace.sign_in_required", e); }
        catch (Auth.ScmApiForbiddenException e) { return MarketError(request, "marketplace.forbidden", e); }
        catch (Auth.ScmApiUnavailableException e) { return MarketError(request, "marketplace.unavailable", e); }
        catch (Auth.ScmApiProtocolException e) { return MarketError(request, "marketplace.unavailable", e); }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception e) when (e is HttpRequestException or JsonException or IOException or UnauthorizedAccessException or InvalidOperationException or
            KeyNotFoundException or FormatException or ArgumentException or OverflowException or BridgeProtocolException or InvalidDataException)
        {
            if (request.Name == "marketplace.trade")
                Auth.ScmAuthDiagnostics.Write("marketplace", "marketplace-bridge", "failed", $"exceptionType={e.GetType().Name}");
            return MarketError(request, "marketplace.unavailable", e);
        }
    }
    private static BridgeDispatchBatch MarketError(BridgeEnvelope request, string code, Exception? exception = null)
    {
        if (request.Name == "marketplace.trade")
            Auth.ScmAuthDiagnostics.Write("marketplace", "marketplace-bridge", "rejected", $"code={code}");
        if (request.Name == "marketplace.read")
        {
            var operation = request.Payload.ValueKind == JsonValueKind.Object &&
                request.Payload.TryGetProperty("operation", out var value) && value.ValueKind == JsonValueKind.String
                ? value.GetString() : null;
            var safeOperation = operation is "reputation" or "categories" or "trending" or "latest" or "search" or
                "hotWords" or "item" or "offers" or "trend" or "acquisition" or "blueprints" or "attachments" or
                "marketItems" or "marketOrders" or "locations" or "timezones" or "categoryListings" or "bestPrices" or "qualityTiers" or "order"
                ? $"operation={operation} " : "";
            Auth.ScmAuthDiagnostics.Write("marketplace", "marketplace-read", "rejected",
                $"{safeOperation}code={code}" + (exception is null ? "" : $" exceptionType={exception.GetType().Name}"));
        }
        return new(BridgeEnvelope.ErrorResponse(request, new(code, "Marketplace read is unavailable.", true)), []);
    }
}
