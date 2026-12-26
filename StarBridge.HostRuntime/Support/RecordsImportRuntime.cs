using System.Text.Json;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Support;

internal abstract class RecordsImportRuntime<TArchive, TResult>(IAsyncDisposable store,
    Func<(BridgeAccountContext? Context, long Generation)> current,
    Func<string?> unavailableReason, Func<string?> verifiedHandle, Func<string?> boundLiveLog,
    string prefix, string readName, Func<BridgeEnvelope, string?> validateRequest,
    Func<string, string, CancellationToken, Action<GameplayHistoryProgress>, TArchive> scanner) : IAsyncDisposable
    where TResult : class
{
    protected abstract Task<BridgeDispatchBatch> ReadAsync(BridgeEnvelope request, BridgeAccountContext? owner, CancellationToken token);
    protected abstract Task<TResult> CommitAsync(BridgeAccountContext owner, TArchive archives,
        Func<bool> guard, CancellationToken token);
    protected string? UnavailableReason() => unavailableReason();
    internal Func<string, string, CancellationToken, Action<GameplayHistoryProgress>, TArchive> Scanner { get; set; } = scanner;
    private readonly object _sync = new();
    private bool _disposed;
    private Scan? _scan;
    private sealed class Scan(BridgeAccountContext owner, long generation, string handle)
    {
        internal readonly string Id = Guid.NewGuid().ToString("N");
        internal readonly BridgeAccountContext Owner = owner;
        internal readonly long Generation = generation;
        internal readonly string Handle = handle;
        internal readonly CancellationTokenSource Cancellation = new();
        internal GameplayHistoryProgress Progress = new("discovering", 0, 0, 0, 0);
        internal string Phase = "discovering";
        internal TResult? Result;
        internal Task Worker = Task.CompletedTask;
        internal bool Finished;
    }
    internal static bool Matches(string name, string prefix, string readName) =>
        name == readName || name == prefix + ".importStart" || name == prefix + ".importRead" || name == prefix + ".importCancel";

    internal static string? Validate(BridgeEnvelope request, string prefix, string readName, params string[] readFields)
    {
        BridgeEnvelopeValidator.ValidateWireShape(request);
        BridgeEnvelopeValidator.RequireCurrentVersion(request);
        var body = request.Payload;
        Profiles.LocalPersonalProfileStore.RejectDuplicates(body);
        var needsId = request.Name == prefix + ".importRead" || request.Name == prefix + ".importCancel";
        if (!Matches(request.Name, prefix, readName) || request.MessageType != BridgeMessageTypes.Request || body.GetRawText().Length > 512 ||
            body.GetProperty("schemaVersion").GetInt32() != 1 ||
            body.EnumerateObject().Any(p => p.Name != "schemaVersion" && !(needsId && p.Name == "scanId") &&
                !(request.Name == readName && readFields.Contains(p.Name))))
            throw new ArgumentException("Invalid records request.");
        var id = needsId ? body.GetProperty("scanId").GetString() : null;
        if (needsId && !Guid.TryParseExact(id, "N", out _)) throw new ArgumentException("Invalid scan id.");
        return id;
    }

    internal async Task<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        try
        {
            token.ThrowIfCancellationRequested();
            var id = validateRequest(request);
            var owner = current();
            bool Current() => !_disposed && !token.IsCancellationRequested && current() == owner;
            if (!Current() || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext != owner.Context || request.SessionGeneration != owner.Generation)
                return Error(request, "accountChanged");
            if (request.Name == readName)
            {
                var response = await ReadAsync(request, owner.Context, token).ConfigureAwait(false);
                if (!Current()) return Error(request, "accountChanged");
                return response;
            }
            lock (_sync)
            {
                if (!Current()) return Error(request, "accountChanged");
                if (request.Name == prefix + ".importStart")
                {
                    var reason = unavailableReason();
                    if (reason is not null) return Error(request, "unavailable", reason);
                    if (_scan is { Finished: false } active)
                    {
                        if (active.Owner != owner.Context || active.Generation != owner.Generation) active.Cancellation.Cancel();
                        return Error(request, "busy");
                    }
                    if (owner.Context is null || verifiedHandle() is not { Length: > 0 } handle)
                        return Error(request, "unavailable", "identityUnverified");
                    _scan?.Cancellation.Dispose();
                    var scan = new Scan(owner.Context, owner.Generation, handle);
                    _scan = scan;
                    scan.Worker = Task.Run(() => RunAsync(scan));
                    return Reply(request, new { scanId = scan.Id });
                }
                var found = _scan;
                if (found is null || found.Id != id || found.Owner != owner.Context || found.Generation != owner.Generation)
                    return Error(request, "scanNotFound");
                if (request.Name == prefix + ".importCancel")
                {
                    if (!found.Finished) found.Cancellation.Cancel();
                    return Reply(request, new { cancelled = true });
                }
                return Reply(request, new { phase = found.Phase, filesTotal = found.Progress.TotalFiles,
                    filesDone = found.Progress.ProcessedFiles, bytesTotal = found.Progress.TotalBytes,
                    bytesDone = found.Progress.ReadBytes, result = found.Result });
            }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception e) when (e is JsonException or InvalidOperationException or KeyNotFoundException or
            FormatException or ArgumentException or BridgeProtocolException)
        { return Error(request, "invalidRequest"); }
        catch (Exception) { return Error(request, "storageUnavailable"); }
    }

    private async Task RunAsync(Scan scan)
    {
        var token = scan.Cancellation.Token;
        bool Current() => !_disposed && !token.IsCancellationRequested && current() == (scan.Owner, scan.Generation) &&
            string.Equals(verifiedHandle(), scan.Handle, StringComparison.OrdinalIgnoreCase) && unavailableReason() is null;
        void Guard() { if (!Current()) throw new OperationCanceledException(); }
        void Report(GameplayHistoryProgress progress)
        {
            Guard();
            lock (_sync) { scan.Progress = progress; scan.Phase = progress.Phase; }
        }
        try
        {
            Guard();
            var path = boundLiveLog();
            if (string.IsNullOrWhiteSpace(path)) throw new IOException();
            var archives = Scanner(path, scan.Handle, token, Report);
            Guard();
            var result = await CommitAsync(scan.Owner, archives, Current, token).ConfigureAwait(false);
            lock (_sync)
            {
                // A completed atomic commit wins a racing cancel; never report a
                // cancelled scan after reporting that it committed no records.
                scan.Result = result;
                scan.Phase = "done";
            }
        }
        catch (OperationCanceledException) { lock (_sync) scan.Phase = "cancelled"; }
        catch (Exception) { lock (_sync) scan.Phase = "failed"; }
        finally { lock (_sync) scan.Finished = true; }
    }

    protected static BridgeDispatchBatch Reply(BridgeEnvelope request, object value) => new(BridgeEnvelope.Response(request, value), []);
    private BridgeDispatchBatch Error(BridgeEnvelope request, string code, string? reason = null) =>
        Failure(prefix, request, code, reason);

    internal static BridgeDispatchBatch Failure(string prefix, BridgeEnvelope request, string code, string? reason = null)
    {
        var message = prefix == "missionRecords" ? "Local mission records operation unavailable." :
            "Local blueprint records operation unavailable.";
        var response = BridgeEnvelope.ErrorResponse(request, new(prefix + "." + code, message, true));
        if (reason is not null) response = response with { Payload = BridgePayload.From(new { schemaVersion = 1, reason }) };
        return new(response, []);
    }

    public async ValueTask DisposeAsync()
    {
        Task pending;
        lock (_sync)
        {
            _disposed = true;
            if (_scan is { Finished: false } scan) scan.Cancellation.Cancel();
            pending = _scan?.Worker ?? Task.CompletedTask;
        }
        await pending.ConfigureAwait(false);
        lock (_sync) _scan?.Cancellation.Dispose();
        await store.DisposeAsync().ConfigureAwait(false);
    }
}
