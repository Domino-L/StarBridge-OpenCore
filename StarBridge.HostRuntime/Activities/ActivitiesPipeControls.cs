using System.Runtime.CompilerServices;
using System.Threading.Channels;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

internal static class ActivitiesPipeControls
{
    internal static async IAsyncEnumerable<BridgeEnvelope> ReadAsync(IBridgeConnection connection,
        IBridgeRequestDispatcher dispatcher, BridgeConnectionWriter writer, CancellationTokenSource lifetime,
        [EnumeratorCancellation] CancellationToken enumeration = default)
    {
        Channel<BridgeEnvelope>? controls = null;
        Task? pump = null;
        var token = lifetime.Token;
        try
        {
            await using var input = connection.ReadAllAsync(token).GetAsyncEnumerator(enumeration);
            while (await input.MoveNextAsync().ConfigureAwait(false))
            {
                var request = input.Current;
                if (request.Name != ActivityBridgeRequestNames.SetOrganizationActivitiesScope)
                {
                    yield return request;
                    continue;
                }

                // A scope update must remain admissible when ordinary request
                // workers are occupied. Allocate this lane only on first use.
                controls ??= Channel.CreateUnbounded<BridgeEnvelope>(new UnboundedChannelOptions
                {
                    SingleReader = true,
                    SingleWriter = true
                });
                pump ??= PumpAsync(controls.Reader);
                if (!controls.Writer.TryWrite(request)) lifetime.Cancel();
            }
        }
        finally
        {
            if (controls is not null)
            {
                controls.Writer.TryComplete();
                lifetime.Cancel();
                try { if (pump is not null) await pump.ConfigureAwait(false); }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { }
            }
        }

        async Task PumpAsync(ChannelReader<BridgeEnvelope> requests)
        {
            try
            {
                await foreach (var request in requests.ReadAllAsync(token).ConfigureAwait(false))
                {
                    var batch = await DispatchAsync().ConfigureAwait(false);
                    await writer.SendAsync(batch.Response, token).ConfigureAwait(false);
                    foreach (var envelope in batch.Events)
                        await writer.SendAsync(envelope, token).ConfigureAwait(false);

                    async ValueTask<BridgeDispatchBatch> DispatchAsync()
                    {
                        try { return await dispatcher.DispatchAsync(request, token).ConfigureAwait(false); }
                        catch (Exception error) when (!token.IsCancellationRequested && error is not BridgeProtocolException)
                        { return new(NativeHostPipeServer.UnexpectedFailure(request, error), []); }
                    }
                }
            }
            catch
            {
                lifetime.Cancel();
                throw;
            }
        }
    }
}
