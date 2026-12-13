using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    // Realtime advances this snapshot without waiting for registration, HTTP
    // startup or reminder I/O. Publication of the first page is tied to the
    // exact snapshot it proved, including races before module publication.
    private sealed class ActivityConnectionSnapshot(BridgeAccountContext owner, long sessionGeneration)
    {
        internal sealed record State(long Generation, ActivitiesModule? Module);
        private State _state = new(0, null);
        internal BridgeAccountContext Owner { get; } = owner;
        internal long SessionGeneration { get; } = sessionGeneration;
        internal State Current => Volatile.Read(ref _state);

        internal void ObserveAlreadyConnected()
        {
            var prior = Current;
            if (prior.Generation == 0)
                Interlocked.CompareExchange(ref _state, prior with { Generation = 1 }, prior);
        }

        internal State Advance()
        {
            State prior, next;
            do
            {
                prior = Current;
                next = prior with { Generation = checked(prior.Generation + 1) };
            } while (!ReferenceEquals(Interlocked.CompareExchange(ref _state, next, prior), prior));
            return next;
        }

        internal bool TryAttach(State expected, ActivitiesModule module) =>
            ReferenceEquals(Interlocked.CompareExchange(ref _state, expected with { Module = module }, expected), expected);

        internal ActivitiesModule? RemoveModule()
        {
            State prior;
            do
            {
                prior = Current;
                if (prior.Module is null) return null;
            } while (!ReferenceEquals(Interlocked.CompareExchange(ref _state, prior with { Module = null }, prior), prior));
            return prior.Module;
        }
    }

    private sealed partial class ActivitiesModule
    {
        private sealed record AttachmentOwner(BridgeAccountContext Context, long SessionGeneration, long InitialConnection);
        private readonly AttachmentOwner _owner;
        private readonly ActivityConnectionSnapshot _connection;
        private readonly ActivityFrameDrain _frames;
        private long ActivityConnectionGeneration => _connection.Current.Generation;
        private long _activitiesSelection;
        private ActivitiesScope? _activitiesInboxScope;

        private void AdvanceActivitiesSelection() => Interlocked.Increment(ref _activitiesSelection);

        internal static void CancelActivityEpoch(CancellationTokenSource? epoch)
        {
            if (epoch is null) return;
            try { epoch.Cancel(); }
            catch (AggregateException) { }
            finally { epoch.Dispose(); }
        }

        internal Action PrepareActivitiesRealtimeConnection(BridgeAccountContext context, long generation, long connection)
        {
            var scope = Volatile.Read(ref _activitiesScope);
            return () => PublishActivitiesConnection(context, generation, connection, scope);
        }
    }
}
