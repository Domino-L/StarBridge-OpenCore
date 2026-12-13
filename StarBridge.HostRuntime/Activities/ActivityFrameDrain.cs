using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

// BeginWrite and MarkRetired run under the activity gate. Completion runs
// directly from the connection's writer, with no activity lock dependency.
internal sealed class ActivityFrameDrain
{
    internal static readonly TimeSpan WaitLimit = BridgeProtocol.DefaultRequestTimeout;
    private readonly List<Task> _writes = [];
    private volatile bool _retired;
    internal bool IsRetired => _retired;

    internal TaskCompletionSource BeginWrite()
    {
        _writes.RemoveAll(write => write.IsCompleted);
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _writes.Add(completion.Task);
        return completion;
    }

    internal void MarkRetired() => _retired = true;

    internal void WaitForWriter()
    {
        // The mark prevents later writes even if the peer has stopped reading.
        // Join only writes already inside the writer lock, so a queued ordinary
        // frame or a writer waiting to check authority cannot extend teardown.
        // 0.7.3 has no server-side write deadline. This bounds the join only;
        // On timeout return without cancelling the in-flight frame; it keeps the ordinary connection token.
        if (_writes.Count != 0) Task.WhenAll(_writes).Wait(WaitLimit);
        _writes.Clear();
    }
}
