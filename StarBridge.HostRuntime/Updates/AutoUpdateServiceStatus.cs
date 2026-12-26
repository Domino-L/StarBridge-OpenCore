namespace StarBridge.HostRuntime.Updates;

public sealed partial class AutoUpdateScheduler
{
    private ServiceStatusStore? _serviceStore;
    private Task _serviceRefresh = Task.CompletedTask;

    public static void RestoreServiceStatus(string dataRoot, string version)
    {
        try
        {
            var store = new ServiceStatusStore(dataRoot, version, FlutterReleaseUpdateSource.ReadTrustedKeysV3());
            RelayServicePolicy.Current.Apply(store.Restore());
        }
        catch (Exception error) when (error is InvalidDataException or IOException or UnauthorizedAccessException)
        {
            // Content errors are handled inside the store. Never retry unsafe paths
            // through a less restrictive file API, or reset an installed policy.
            System.Diagnostics.Trace.WriteLine("service-status-storage-unavailable");
        }
    }

    // Never on the sender's thread: it may hold the account or request locks.
    private void MigrationChanged() => _ = Task.Run(() =>
    {
        lock (_gate) { if (!_disposed) Changed?.Invoke(WithAvailability(_snapshot)); }
    });

    private void QueueServiceRefresh(bool? domestic)
    {
        if (_serviceStore is null || !_serviceRefresh.IsCompleted) return;
        // No shared update deadline, download slot, metadata lock or dependency on manifest success.
        _serviceRefresh = Task.Run(async () =>
        {
            try
            {
                using var lease = _network.Enter(_lifetime.Token);
                if (lease is null) return;
                using var http = new HttpClient(new GameGuard(FlutterReleaseUpdateSource.CreateTransport(), BeforeSend));
                var status = await _serviceStore.RefreshAsync(http, _mirrors, domestic, _now,
                    lease.Token, () => lease.RequireCurrent());
                lease.RequireCurrent();
                lock (_gate)
                {
                    if (_disposed || status is null) return;
                    var previous = RelayServicePolicy.Current.Changed;
                    RelayServicePolicy.Current.Apply(status);
                    if (previous.IsCancellationRequested) Changed?.Invoke(WithAvailability(_snapshot));
                }
            }
            catch (OperationCanceledException) { }
            catch (Exception error) when (error is InvalidDataException or IOException or UnauthorizedAccessException)
            {
                System.Diagnostics.Trace.WriteLine("service-status-storage-unavailable");
            }
            catch (Exception) { System.Diagnostics.Trace.WriteLine("service-status-refresh-failed"); }
        });
    }
}
