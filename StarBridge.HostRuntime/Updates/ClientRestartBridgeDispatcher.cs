using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Updates;

/// <summary>Accepted only while the account-changed notice applies, and once at a
/// time. The UI sends no path, process or reason.</summary>
public sealed class ClientRestartBridgeDispatcher : IBridgeRequestDispatcher
{
    public const string RequestName = "application.restart";
    public const string Capability = "application.restart.v1";
    private readonly Func<bool> _applicable;
    private readonly Func<long> _generation;
    private readonly Func<CancellationToken, Task<Func<TimeSpan>>> _start;
    private int _busy;
    // Less than this left and the exit may outlast the helper's wait.
    private static readonly TimeSpan ReuseLimit = TimeSpan.FromSeconds(30);
    private Func<TimeSpan>? _waiting;
    private volatile bool _disposed;

    public ClientRestartBridgeDispatcher(AccountBridgeRuntime account, ClientRestartInstallation installation)
        : this(() => account.FirstUseMode?.RecoveryReason == "accountChanged",
            () => account.FirstUseMode?.ControlGeneration ?? -1, installation.StartAsync) { }

    internal ClientRestartBridgeDispatcher(Func<bool> applicable, Func<long> generation,
        Func<CancellationToken, Task<Func<TimeSpan>>> start)
    { _applicable = applicable; _generation = generation; _start = start; }

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        var entered = false;
        try
        {
            cancellationToken.ThrowIfCancellationRequested();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (_disposed || request.SessionGeneration != _generation() || request.MessageType != BridgeMessageTypes.Request ||
                request.Name != RequestName || request.AccountContext is not null ||
                request.Payload.ValueKind != JsonValueKind.Object || request.Payload.EnumerateObject().Count() != 1 ||
                !request.Payload.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
                !schema.TryGetInt32(out var version) || version != 1) return Failed(request);
            if (!_applicable()) return Error(request, "application.restart_not_applicable", "No restart is needed.");
            entered = Interlocked.CompareExchange(ref _busy, 1, 0) == 0;
            if (!entered) return Failed(request);
            // The confirmed helper still waits when an exit was called off: the
            // next exit uses it. One that gave up waiting is replaced. One about
            // to give up is neither: two helpers would open two clients.
            var left = _waiting?.Invoke() ?? TimeSpan.Zero;
            if (left > TimeSpan.Zero && left < ReuseLimit) return Failed(request);
            if (left <= TimeSpan.Zero)
                _waiting = await _start(cancellationToken).ConfigureAwait(false);
            return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, accepted = true },
                preserveRequestAccountContext: false), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch { return Failed(request); }
        finally { if (entered) Volatile.Write(ref _busy, 0); }
    }

    private static BridgeDispatchBatch Failed(BridgeEnvelope request) =>
        Error(request, "application.restart_failed", "The restart could not be prepared.");
    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code, string message) =>
        new(BridgeEnvelope.ErrorResponse(request, new BridgeError(code, message)), []);
    public void Dispose() => _disposed = true;
}
