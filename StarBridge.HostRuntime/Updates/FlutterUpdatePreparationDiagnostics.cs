using StarBridge.HostRuntime.Auth;

namespace StarBridge.HostRuntime.Updates;

internal sealed class FlutterUpdatePreparationDiagnostics
{
    private readonly string _correlationId = ScmAuthDiagnostics.NewCorrelationId();
    private readonly System.Diagnostics.Stopwatch _elapsed = System.Diagnostics.Stopwatch.StartNew();

    internal string Step { get; set; } = "request";
    internal Exception? LastMirrorFailure { get; set; }

    internal void Rejected(string exceptionType) => Write(Step, $"exceptionType={exceptionType}");

    internal void Failed(Exception error)
    {
        var step = error is OperationCanceledException ? "cancelled" : Step;
        if (error is not OperationCanceledException && LastMirrorFailure is not null)
            error = LastMirrorFailure;
        var detail = $"exceptionType={error.GetType().Name}";
        if (error is HttpRequestException { StatusCode: { } status })
            detail += $" status={(int)status}";
        // Cancelled covers both the user and an expired limit: keep where it stopped, and when.
        if (error is OperationCanceledException) detail += $" at={Step} elapsedMs={_elapsed.ElapsedMilliseconds}";
        Write(step, detail);
    }

    private void Write(string step, string detail) =>
        ScmAuthDiagnostics.Write(_correlationId, $"applicationUpdates.prepare.{step}", "failed", detail);
}
