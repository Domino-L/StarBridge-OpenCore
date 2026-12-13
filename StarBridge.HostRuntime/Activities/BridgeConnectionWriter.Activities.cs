using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

internal sealed partial class BridgeConnectionWriter
{
    private async ValueTask<bool> TrySendActivityAsync(IBridgeConnection transport, BridgeEnvelope envelope,
        CancellationToken token)
    {
        if (ActivityResponseDelivery.For(envelope) is not { } delivery) return false;
        var frame = delivery.Select(envelope, out var completion);
        if (frame is null) return true;
        try
        {
            if (frame.MessageType == BridgeMessageTypes.Event)
                frame = frame with { Sequence = checked(++_sequence) };
            // Same transport, connection lifetime and failure path as an ordinary frame.
            // Authority can change after selection without interrupting the length/payload write.
            await transport.SendAsync(frame, token).ConfigureAwait(false);
        }
        finally { completion?.TrySetResult(); }
        return true;
    }
}
