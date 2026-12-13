using System.Net;
using System.Net.Http.Json;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

// W5A review R1 P0: an installed first-use online account reaches business requests through
// NativeAccountRuntimeBinding → FirstUseBusinessInstallation → DispatchCoreAsync, not the root lane.
// Before the fix the four daily sign methods were advertised but answered capability_unavailable here.
internal static partial class FirstUseBusinessOwnerTests
{
    internal static async Task DailySignInstalled()
    {
        using var f = new Fixture(); f.Original.Clock.AllowTimers = true; await f.Start();
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var routes = new List<string>();
        f.Original.Transport.DailySignRequest = (request, _) =>
        {
            lock (routes) routes.Add(request.RequestUri!.AbsolutePath.Split('/')[^1]);
            object body = request.RequestUri!.AbsolutePath.EndsWith("/probabilities", StringComparison.Ordinal)
                ? new { schemaVersion = 1, wordbookVersion = 59, rarities = new[] { new { key = "iron", percent = 100 } },
                    nonQuantumFortunes = new[] { new { key = "blessing", percent = 100 } },
                    quantumFortunes = new[] { new { key = "super-lucky", percent = 100 } } }
                : new { schemaVersion = 1, time = new { serverTime = "2030-01-01T16:04:00Z", beijingDate = "2030-01-02",
                    nextResetAt = "2030-01-02T16:00:00Z" }, sign = (object?)null };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(body) });
        };
        var (prepared, callbacks, sources) = await AdmissionPreparation(f, native);
        var install = prepared.StageInstallation(callbacks, sources)!;

        // Candidate owner before installation: no request, no OAuth, "signedOut".
        var before = f.Original.Transport.Requests;
        var candidate = await install.Owner.DispatchAsync(BridgeEnvelope.Request("dailySign.read", Id(), install.Owner.Generation,
            new { schemaVersion = 1 }, f.Original.Host!.GameplayTimeContext));
        Check(candidate.Response.Status == BridgeResponseStatuses.Ok &&
            candidate.Response.Payload.GetProperty("status").GetString() == "signedOut" &&
            f.Original.Transport.Requests == before && routes.Count == 0, "first-use candidate makes no daily sign request");

        Check(install.Configure(_ => { }) && install.TryActivate(), "Actual first-use installation must activate.");
        Check(native.InstallBusiness(install) is { IsCurrent: true }, "Native routes business to the installed graph.");
        foreach (var name in new[] { "dailySign.read", "dailySign.probabilities" })
        {
            var reply = await native.DispatchAsync(BridgeEnvelope.Request(name, Id(), native.Generation,
                new { schemaVersion = 1 }, f.Original.Host.GameplayTimeContext));
            Check(reply.Response.Status == BridgeResponseStatuses.Ok &&
                reply.Response.Payload.GetProperty("status").GetString() == "ok", name + " answers through the installed lane");
        }
        Check(routes.SequenceEqual(["read", "probabilities"]), "installed lane reaches Hong Kong once per method");
        Check(await Finish(install.RetireAsync()), "Original installation must physically retire.");
    }
}
