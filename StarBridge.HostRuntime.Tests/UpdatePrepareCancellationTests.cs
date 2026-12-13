using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

// TODO 73: the dialog's "取消下载" sends bridge.cancel for applicationUpdates.prepare.
// The Host must register that request (it has no account context) so the cancel
// reaches the preparation token; other account-agnostic requests stay out.
internal static class UpdatePrepareCancellationTests
{
    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private static BridgeEnvelope CancelOf(string target, long generation = 7) =>
        BridgeEnvelope.Request("bridge.cancel", "cancel-" + target, generation, new { targetCorrelationId = target });

    internal static async Task Verify()
    {
        await using (var reads = new BridgeReadCancellation(default))
        {
            var prepare = BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.PrepareRequestName, "prepare-1", 7,
                new { schemaVersion = 1, version = "0.7.4" });
            Require(reads.Register(prepare), "prepare registers");
            var token = reads.TokenFor(prepare);
            Require(token.CanBeCanceled && !token.IsCancellationRequested, "prepare gets its own live token");
            Require(!reads.Cancel(CancelOf("prepare-1", generation: 8)), "a cancel from another session generation is ignored");
            Require(!token.IsCancellationRequested, "prepare keeps running after a foreign cancel");
            Require(reads.Cancel(CancelOf("prepare-1")), "cancel reaches prepare");
            Require(token.IsCancellationRequested, "prepare token is cancelled");
            await reads.CompleteAsync(prepare);
            Require(!reads.Cancel(CancelOf("prepare-1")), "a completed prepare is no longer cancellable");
        }

        await using (var reads = new BridgeReadCancellation(default))
        {
            // Account-agnostic requests other than prepare are still not registered.
            var check = BridgeEnvelope.Request("applicationUpdates.check", "check-1", 7, new { schemaVersion = 1 });
            Require(reads.Register(check), "check passes through");
            Require(!reads.Cancel(CancelOf("check-1")), "check is not cancellable");
            var handoff = BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.HandoffRequestName, "handoff-1", 7,
                new { schemaVersion = 1, ticket = new string('a', 32) });
            Require(reads.Register(handoff), "handoff passes through");
            Require(!reads.Cancel(CancelOf("handoff-1")), "handoff (installation) is never cancellable");

            // Prepare with an account context is malformed; it is not registered either.
            var withAccount = BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.PrepareRequestName, "prepare-2", 7,
                new { schemaVersion = 1, version = "0.7.4" }, new("integration", "synthetic", "owner"));
            Require(reads.Register(withAccount), "malformed prepare passes through to its dispatcher");
            Require(!reads.Cancel(CancelOf("prepare-2")), "malformed prepare is not cancellable");

            // Audited account reads keep their rule: no account context, no registration.
            var read = BridgeEnvelope.Request("profile.getDisplayData", "read-1", 7, new { schemaVersion = 1 });
            Require(reads.Register(read), "read without account passes through");
            Require(!reads.Cancel(CancelOf("read-1")), "read without account is not cancellable");
        }
    }
}
