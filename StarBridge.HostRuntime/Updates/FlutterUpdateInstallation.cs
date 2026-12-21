namespace StarBridge.HostRuntime.Updates;

public sealed record FlutterUpdatePrepared(string Ticket, string Version);
public sealed record FlutterUpdateProgress(string Phase, long ReceivedBytes, long? TotalBytes);

/// <summary>Host-owned installation ticket. Flutter never supplies a path or package.
/// Composition must supply a trusted helper handoff before advertising installation.</summary>
public sealed class FlutterUpdateInstallation
{
    private readonly Func<string, Action<FlutterUpdateProgress>?, CancellationToken, FlutterUpdatePreparationDiagnostics?, Task<string>> _stage;
    private readonly Func<string, CancellationToken, Task> _handoff;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private (string Ticket, string Version, string Path, Func<bool> Current)? _prepared;
    internal Func<CancellationToken, Task<ApplicationUpdateCheck?>>? CheckRecoveryAsync { get; init; }
    public Func<CancellationToken, Task>? SilentHandoffAsync { get; set; }
    public Action? RevokeSilentHandoff { get; set; }

    public FlutterUpdateInstallation(FlutterUpdateRuntime runtime, string ownedRoot,
        Func<string, CancellationToken, Task> trustedHandoff)
        : this((version, _, token, diagnostics) => runtime.StageAsync(ownedRoot, token, version, diagnostics), trustedHandoff) { }

    internal FlutterUpdateInstallation(Func<string, CancellationToken, Task<string>> stage,
        Func<string, CancellationToken, Task> handoff)
        : this((version, progress, token) => stage(version, token), handoff) { }

    internal FlutterUpdateInstallation(Func<string, Action<FlutterUpdateProgress>?, CancellationToken, Task<string>> stage,
        Func<string, CancellationToken, Task> handoff)
        : this((version, progress, token, _) => stage(version, progress, token), handoff) { }

    internal FlutterUpdateInstallation(
        Func<string, Action<FlutterUpdateProgress>?, CancellationToken, FlutterUpdatePreparationDiagnostics?, Task<string>> stage,
        Func<string, CancellationToken, Task> handoff)
    { _stage = stage; _handoff = handoff; }

    public Task<FlutterUpdatePrepared> PrepareAsync(string version, Func<bool> current,
        CancellationToken cancellation, Action<FlutterUpdateProgress>? progress = null) =>
        PrepareAsync(version, current, cancellation, progress, null);

    internal async Task<FlutterUpdatePrepared> PrepareAsync(string version, Func<bool> current,
        CancellationToken cancellation, Action<FlutterUpdateProgress>? progress, FlutterUpdatePreparationDiagnostics? diagnostics)
    {
        if (!await _gate.WaitAsync(0, cancellation)) throw new InvalidOperationException("Update operation in progress.");
        try
        {
            _prepared = null;
            RequireCurrent(current, cancellation);
            if (diagnostics is not null) diagnostics.Step = "staging";
            var path = await _stage(version, progress, cancellation, diagnostics);
            if (diagnostics is not null) diagnostics.Step = "session";
            RequireCurrent(current, cancellation);
            var ticket = Guid.NewGuid().ToString("N");
            _prepared = (ticket, version, path, current);
            return new(ticket, version);
        }
        finally { _gate.Release(); }
    }

    public async Task HandoffAsync(string ticket, Func<bool> current, CancellationToken cancellation)
    {
        if (!await _gate.WaitAsync(0, cancellation)) throw new InvalidOperationException("Update operation in progress.");
        try
        {
            RequireCurrent(current, cancellation);
            var prepared = _prepared;
            if (prepared is null || prepared.Value.Ticket != ticket) throw new InvalidOperationException("Unknown update ticket.");
            RequireCurrent(prepared.Value.Current, cancellation);
            // Never replay an uncertain handoff. A new explicit preparation is required.
            _prepared = null;
            await _handoff(prepared.Value.Path, cancellation);
            RequireCurrent(current, cancellation);
        }
        finally { _gate.Release(); }
    }

    private static void RequireCurrent(Func<bool> current, CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        if (!current()) throw new InvalidOperationException("Update session changed.");
    }
}
