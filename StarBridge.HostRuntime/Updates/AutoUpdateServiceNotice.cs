using StarBridge.HostRuntime.Lifecycle;

namespace StarBridge.HostRuntime.Updates;

public sealed partial class AutoUpdateScheduler
{
    private AutoUpdateSnapshot WithAvailability(AutoUpdateSnapshot snapshot)
    {
        using var lease = _network.Enter();
        var reason = lease?.IsCurrent != true ? "network-disabled" :
            !NetworkAvailable() ? "offline" : snapshot.State == "failed" ? "update-failed" : null;
        return snapshot with { UpdateUnavailableReason = reason };
    }

    private AutoUpdateSnapshot WithServiceStatus(AutoUpdateSnapshot snapshot, AutoUpdatePreferences state) =>
        snapshot with
        {
            CurrentVersionBlocked = SameInstalledVersion(state.ServiceStatusVersion, _currentVersion) && state.CurrentVersionBlocked,
            EndOfServiceAt = SameInstalledVersion(state.NoticeVersion, _currentVersion) ? state.EndOfServiceAt : null
        };

    private static bool SameInstalledVersion(string? left, string right)
    {
        try { return ApplicationUpdateVersion.ParseInstalled(left) == ApplicationUpdateVersion.ParseInstalled(right); }
        catch (InvalidDataException) { return false; }
    }

    private async Task ReadServiceNoticeAsync(bool? domestic, CancellationToken token, DeviceNetworkAdmission.Lease lease)
    {
        var state = _store.ReadStateForCheck();
        var notice = await FlutterServiceNotice.FetchAsync(_manifestHttp, _mirrors, domestic, _keys,
            candidate => candidate.IsFresh(state, _now()), token);
        lock (_gate)
        {
            token.ThrowIfCancellationRequested();
            lease.RequireCurrent();
            if (notice is null)
            {
                // Retain replay watermark, but no stale announcement after an optional-resource failure.
                state = _store.UpdateState(current => current with { NoticeVersion = null, EndOfServiceAt = null });
            }
            else if (notice.IsFresh(_store.ReadStateForCheck(), _now()))
            {
                var entry = notice.Notices.FirstOrDefault(n => SameInstalledVersion(n.Version, _currentVersion));
                state = _store.UpdateState(current => current with
                {
                    NoticeIssuedAt = FlutterServiceNotice.Timestamp(notice.IssuedAt),
                    NoticePayloadSha256 = notice.PayloadSha256(), NoticeVersion = _currentVersion,
                    EndOfServiceAt = entry?.EndOfServiceAt
                });
            }
            else return;
            Publish(WithServiceStatus(_snapshot, state));
        }
    }
}
