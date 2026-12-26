using System.Net.Http;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    // Accessed only under _refreshGate. Never persisted or keyed by a token.
    private string? _restoreBackoffAccount;
    private int _restoreFailureCount;
    private DateTimeOffset _restoreRetryAt;
    private bool _restoreBackoffLogged;
    private long _restoreQuietUntil;
    private volatile ScmUpstreamBlockedException? _restoreBlock;
    internal Func<double> RestoreBackoffRandom { get; init; } = Random.Shared.NextDouble;

    /// <summary>The last recovery failed because SCM itself is blocked, not because of the credential.</summary>
    internal bool RestoreBlocked => _restoreBlock is not null;

    /// <summary>A sign-in needs all three requests; do not open the browser for one that cannot finish.</summary>
    internal void ThrowIfSignInBlocked()
    {
        var (gate, current) = (scmHttpClient.BlockGate, options);
        if ((gate.Cooling(current.AuthorizeEndpoint, HttpMethod.Get) ?? gate.Cooling(current.TokenEndpoint, HttpMethod.Post) ??
            gate.Cooling(current.MeEndpoint, HttpMethod.Get)) is { } blocked) throw blocked;
    }

    // Read before taking _refreshGate, so the wait window writes no lines at all.
    private bool RestoreQuiet => SessionNow.UtcTicks < Interlocked.Read(ref _restoreQuietUntil);

    private void ResetRestoreBackoff()
    {
        _restoreBackoffAccount = null;
        _restoreFailureCount = 0;
        _restoreRetryAt = default;
        _restoreBackoffLogged = false;
        _restoreBlock = null;
        Interlocked.Exchange(ref _restoreQuietUntil, 0);
    }

    private void SelectRestoreBackoffAccount(string? accountKey)
    {
        if (string.Equals(_restoreBackoffAccount, accountKey, StringComparison.Ordinal)) return;
        ResetRestoreBackoff();
        _restoreBackoffAccount = accountKey;
    }

    private void ThrowIfRestoreBackoff(string correlationId)
    {
        var remaining = _restoreRetryAt - SessionNow;
        if (remaining <= TimeSpan.Zero) return;
        if (!_restoreBackoffLogged)
        {
            _restoreBackoffLogged = true;
            ScmAuthDiagnostics.Write(correlationId, "refresh-token", "backoff",
                $"attempts={_restoreFailureCount} waitSeconds={(int)Math.Ceiling(remaining.TotalSeconds)}");
            Interlocked.Exchange(ref _restoreQuietUntil, _restoreRetryAt.UtcTicks);
        }
        throw new ScmRefreshTemporarilyUnavailableException("Session recovery is temporarily unavailable.", _restoreBlock);
    }

    private void RecordRestoreFailure(Exception error)
    {
        _restoreBlock = ScmUpstreamBlockedException.Find(error);
        _restoreBackoffLogged = false;
        if (_restoreBlock is { Local: true } held)
        {
            // Nothing was sent, so this is no new failure: wait only as long as the brake.
            _restoreRetryAt = SessionNow + held.RetryAfter;
            return;
        }
        _restoreFailureCount = Math.Min(_restoreFailureCount + 1, 31);
        var seconds = Math.Min(300d, 5d * Math.Pow(2, Math.Min(_restoreFailureCount - 1, 6)));
        var jitter = 0.8d + 0.4d * Math.Clamp(RestoreBackoffRandom(), 0d, 1d);
        // Five minutes is also the absolute ceiling after jitter. A block has its own
        // brake, so this wait must not outlast it.
        _restoreRetryAt = SessionNow.AddSeconds(Math.Min(_restoreBlock is null ? 300d : 60d, seconds * jitter));
    }
}
