using System.Diagnostics;

namespace StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateExitPermit
{
    private const string Name = "silent-permit.json";
    private sealed record Permit(DateTimeOffset Expires);
    internal static void Grant(string root) => InstalledUpdateFiles.Write(Path.Combine(root, Name),
        new Permit(DateTimeOffset.UtcNow.AddMinutes(2)), replace: true);
    internal static void Revoke(string root) => File.Delete(Path.Combine(root, Name));
    internal static void Require(string root) {
        var permit = InstalledUpdateFiles.Read<Permit>(Path.Combine(root, Name), 1024);
        var now = DateTimeOffset.UtcNow;
        if (permit.Expires <= now || permit.Expires > now.AddMinutes(2)) throw new InvalidDataException("silent-permit-expired");
    }
}

// Atomic admission keeps cancellation callbacks nonblocking even if Windows
// Process.Start stalls. A final clock check also protects the receipt/permit.
internal sealed class UpdateStartPermission : IDisposable
{
    private readonly Func<long> _clock;
    private readonly long _deadline;
    private readonly CancellationToken _token;
    private readonly CancellationTokenRegistration _registration;
    private int _state; // 0 pending, 1 start admitted, 2 revoked/expired
    internal UpdateStartPermission(CancellationToken token, TimeSpan budget, Func<long>? clock = null) {
        _clock = clock ?? Stopwatch.GetTimestamp;
        _token = token;
        _deadline = Math.Min(checked(_clock() + (long)(budget.TotalSeconds * Stopwatch.Frequency)), clock is null ? SilentUpdatePolicy.CurrentDeadline ?? long.MaxValue : long.MaxValue);
        _registration = token.Register(() => { Interlocked.CompareExchange(ref _state, 2, 0); });
    }
    internal void RequireCurrent(CancellationToken token) {
        _token.ThrowIfCancellationRequested();
        token.ThrowIfCancellationRequested();
        if (_clock() >= _deadline) {
            Interlocked.CompareExchange(ref _state, 2, 0);
            throw new OperationCanceledException("Update start permission expired.");
        }
        if (Volatile.Read(ref _state) == 2) throw new OperationCanceledException("Update start permission revoked.");
    }
    internal T Start<T>(CancellationToken token, Func<T> start) {
        RequireCurrent(token);
        if (Interlocked.CompareExchange(ref _state, 1, 0) != 0)
            throw new OperationCanceledException("Update start permission already consumed.");
        RequireCurrent(token);
        return start();
    }
    public void Dispose() => _registration.Dispose();
}
