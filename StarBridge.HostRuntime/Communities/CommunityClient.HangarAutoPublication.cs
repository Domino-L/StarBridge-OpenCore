using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    // Import may update only an existing explicit audience. Never infer consent
    // from the selected page, directory membership or the old sharing boolean.
    /// <param name="carriedImagesRejected">
    /// Set when the inventory carries remembered images. If the relay refuses the publication (403), it is sent once
    /// more without images and this is called.
    /// </param>
    internal async Task<CommunityCommand> UpdateSharedHangarAsync(string bearer, Action current,
        Func<CommunityPublishedShip[]> inventorySource, CancellationToken token, Action? carriedImagesRejected = null,
        PositivePublicationSend? sendPositive = null)
    {
        if (!await _write.WaitAsync(0, token)) return new("rejected", "busy");
        var sent = false;
        try
        {
            current();
            var inventory = inventorySource();
            var consent = await ReadHangarConsent(bearer, token);
            current();
            if (!consent.Explicit || consent.Codes.Length == 0) return new("accepted");
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(12));
            current();
            token.ThrowIfCancellationRequested();
            async Task<HttpResponseMessage> Put(CommunityPublishedShip[] ships)
            {
                using var request = new HttpRequestMessage(HttpMethod.Put, new Uri(_origin, HangarSharingPath + "/publish"))
                {
                    Content = JsonContent.Create(new { schemaVersion = 1, version = consent.Version,
                        selectedCodes = consent.Codes, ships })
                };
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
                Task<HttpResponseMessage> Send()
                {
                    sent = true;
                    return _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
                }
                return await (sendPositive is null ? Send() : sendPositive(Send, deadline.Token));
            }
            var first = await Put(inventory);
            if (first.StatusCode == HttpStatusCode.Forbidden && carriedImagesRejected is not null &&
                inventory.Any(ship => ship.ImageMediaId is not null))
            {
                // A refusal is certain: the same version is sent once more without the remembered images.
                first.Dispose();
                inventory = HangarSharedImageCarry.WithoutImages(inventory);
                carriedImagesRejected();
                first = await Put(inventory);
            }
            using var response = first;
            if (response.StatusCode != HttpStatusCode.OK)
                return new(response.StatusCode == HttpStatusCode.Conflict ? "rejected" : "unknown", "refreshRequired");
            var saved = await ParseHangarResponse(response, deadline.Token, inventory.Length);
            current();
            return saved.Explicit && saved.Version != consent.Version && saved.Codes.SequenceEqual(consent.Codes)
                ? new("accepted") : new("unknown", "outcomeUnknown");
        }
        // No ship key yet: nothing was sent; "unavailable" is retried later.
        catch (LocalHangarStoreException error) when (ShipKeyGate.IsUnavailable(error)) { return ShipKeyGate.Waiting; }
        catch (LocalHangarStoreException) { return new("rejected", "localHangarRequired"); }
        catch (AccountBridgeHostException error) when (SharingConsentErrors.IsBlock(error.Code)) { throw; }
        catch (AccountBridgeHostException e) when (!sent && e.Code == "communities.unavailable" && e.Retryable)
        { return new("rejected", token.IsCancellationRequested ? "cancelled" : "unavailable"); }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException)
        { return new(sent ? "unknown" : "rejected", sent ? "outcomeUnknown" :
            token.IsCancellationRequested ? "cancelled" : "unavailable"); }
        catch (Exception e) when (e is AccountBridgeHostException or BridgeStaleGenerationException or System.Text.Json.JsonException or
            InvalidOperationException or KeyNotFoundException or FormatException)
        { return new(sent ? "unknown" : "rejected", "refreshRequired"); }
        finally { _write.Release(); }
    }
}
