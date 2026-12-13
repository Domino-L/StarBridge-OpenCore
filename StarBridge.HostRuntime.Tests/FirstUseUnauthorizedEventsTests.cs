using System.Net;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class FirstUseBusinessOwnerTests
{
    // TODO 119: a 401 on an installed first-use request that moves the account to a new
    // generation must not be reduced to a bare "cancelled": the client needs the
    // account.changed of the current generation to ask for reauthorization.
    internal static async Task InstallationUnauthorizedKeepsAccountChanged()
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.Capabilities = ["profile.read"];
        var summaryRequests = 0;
        f.Original.Transport.PointsSummaryRequest = _ =>
        {
            Interlocked.Increment(ref summaryRequests);
            return new HttpResponseMessage(HttpStatusCode.Unauthorized) { Content = new StringContent("{}") };
        };
        await f.Start();
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var (prepared, callbacks, sources) = await AdmissionPreparation(f, native);
        var install = prepared.StageInstallation(callbacks, sources)!;
        Check(install.Configure(_ => { }) && install.TryActivate(), "Activate the first-use installation.");
        await Finish(install.Owner.PointsOwnershipRefresh);
        var context = f.Original.Host!.CurrentContext;
        var before = install.Owner.Generation;
        // The refresh after the 401 is rejected too, so the session cannot recover in place.
        f.Original.Transport.RejectRefresh = true;
        var batch = await install.DispatchAsync(BridgeEnvelope.Request(PointsReadSummary, Id(), before,
            new { schemaVersion = 1 }, context));
        var after = install.Owner.Generation;
        var events = string.Join(",", batch.Events.Select(e => e.Name + "@" + e.SessionGeneration));
        var detail = $"(status: {batch.Response.Status}, error: {batch.Response.Error?.Code}, " +
            $"generation {before}->{after}, events: [{events}], summary requests: {Volatile.Read(ref summaryRequests)})";
        Check(Volatile.Read(ref summaryRequests) >= 1, "The summary request reached transport " + detail);
        Check(batch.Response.Status != BridgeResponseStatuses.Ok, "A 401 summary is not a success " + detail);
        // A rejected refresh ends the SCM session: the installation is no longer active and the
        // account moves to a new generation. That transition must reach the client.
        Check(after != before && !install.IsActive, "The 401 ends the installed session " + detail);
        Check(batch.Events.Any(e => e.Name == "account.changed" && e.SessionGeneration == after),
            "A 401 that ends the session keeps the current account.changed " + detail);
        Check(batch.Events.All(e => e.Name == "account.changed" && e.SessionGeneration == after),
            "Only the current account.changed survives, no stale domain events " + detail);
        await Finish(install.SealAndDrainAsync());
        Check(await Finish(install.RetireAsync()), "Retire the first-use installation.");
    }
}
