using System.Net.Http;

namespace StarBridge.HostRuntime.Account;

// Check the authority and hand the request to the transport in the same critical
// section. Response ownership and projection validity have separate checks.
internal sealed class ActivityRequestFence(object gate, Action<HttpRequestMessage> beforeSend)
{
    internal Task<HttpResponseMessage> SendAsync(HttpClient client, HttpRequestMessage request, CancellationToken token)
    {
        lock (gate)
        {
            token.ThrowIfCancellationRequested();
            beforeSend(request);
            return client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
        }
    }
}
