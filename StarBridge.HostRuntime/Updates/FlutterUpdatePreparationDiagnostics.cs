using StarBridge.HostRuntime.Auth;

namespace StarBridge.HostRuntime.Updates;

internal sealed class FlutterUpdatePreparationDiagnostics
{
    private readonly string _correlationId = ScmAuthDiagnostics.NewCorrelationId();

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
        Write(step, detail);
    }

    private void Write(string step, string detail) =>
        ScmAuthDiagnostics.Write(_correlationId, $"applicationUpdates.prepare.{step}", "failed", detail);
}
