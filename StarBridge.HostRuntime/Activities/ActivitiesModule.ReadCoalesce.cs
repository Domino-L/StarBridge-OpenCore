namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        // A connection observed this soon after a fresh page read cannot have
        // missed a change the read did not already see, unless a hint came in.
        private static readonly TimeSpan FreshReadWindow = TimeSpan.FromSeconds(10);

        private long? _activityMainReadAt;
        private long _activityHintAt = long.MinValue;

        // Called under the scope gate with the read's own start timestamp.
        private void RecordActivityMainRead(long started) => _activityMainReadAt = started;

        private void RecordActivityHint() => Interlocked.Exchange(ref _activityHintAt, _activityClock.GetTimestamp());

        /// <summary>
        /// True when the scope's last page read started within the fresh window
        /// and no activity hint arrived since it started.
        /// </summary>
        private bool ActivityReadStillFresh()
        {
            if (_activityMainReadAt is not { } read) return false;
            return Interlocked.Read(ref _activityHintAt) < read &&
                _activityClock.GetElapsedTime(read, _activityClock.GetTimestamp()) < FreshReadWindow;
        }
    }
}
