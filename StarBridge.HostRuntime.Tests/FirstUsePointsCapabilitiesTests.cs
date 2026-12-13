using System.Net;
using System.Net.Http.Json;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class FirstUseBusinessOwnerTests
{
    internal static Task FirstUsePointsCapabilitiesFollowInstallation() =>
        CheckPointsInstallation("profile.read", [PointsReadSummary, PointsReadCatalog, PointsReadOwned, PointsReadEntries]);

    internal static Task FirstUsePointsWritesFollowInstallation() =>
        CheckPointsInstallation("profile.write", [PointsRedeem, PointsSyncScm]);

    private static async Task CheckPointsInstallation(string scope, string[] expectedCapabilities)
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.Capabilities = [scope];
        var summaryRequests = 0;
        var redemptionRequests = 0;
        var syncRequests = 0;
        const string itemId = "visor.verdict-v2";
        f.Original.Transport.PointsSummaryRequest = request =>
        {
            Check(request.Method == HttpMethod.Get, "Points summary uses GET.");
            Interlocked.Increment(ref summaryRequests);
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = JsonContent.Create(new
                {
                    schemaVersion = 1, balance = 250, earnedTotal = 300, spentTotal = 50, drawThisMonth = 1,
                    backfill = new { own = "done", scm = "pending" },
                    scmSync = new { lastAtUtc = (string?)null, state = "ok" }
                })
            };
        };
        if (scope == "profile.write")
        {
            f.Original.Transport.PointsWriteRequest = request =>
            {
                Check(request.Method == HttpMethod.Post, "Points writes use POST.");
                if (request.RequestUri!.AbsolutePath == "/app-api/starbridge/v1/points/redemptions")
                {
                    Interlocked.Increment(ref redemptionRequests);
                    return new(HttpStatusCode.Created)
                    {
                        Content = JsonContent.Create(new { redemptionId = 15, itemId, price = 1200, balance = 500 })
                    };
                }
                Check(request.RequestUri.AbsolutePath == "/app-api/starbridge/v1/points/scm-sync", "Expected SCM sync route.");
                Interlocked.Increment(ref syncRequests);
                return new(HttpStatusCode.OK)
                {
                    Content = JsonContent.Create(new { schemaVersion = 1, state = "ok", cached = true, granted = Array.Empty<object>(), balance = 500 })
                };
            };
        }
        await f.Start();
        var candidate = f.Original.Candidate!;
        using var handshake = new HostBridgeDispatcher("points-first-use", () => candidate.Generation,
            additionalCapabilities: () => candidate.AdditionalHostCapabilities);

        async Task CheckHandshake(HostBridgeDispatcher dispatcher, long generation, string phase, string[] expected)
        {
            var reply = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("host.hello", Id(), generation,
                new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
            Check(reply.Status == BridgeResponseStatuses.Ok, $"Points handshake must succeed {phase} for {scope}.");
            var actual = reply.Payload.GetProperty("hostCapabilities").EnumerateArray()
                .Select(value => value.GetString()!)
                .Where(value => value.StartsWith("points.", StringComparison.Ordinal));
            Check(actual.Order(StringComparer.Ordinal).SequenceEqual(expected.Order(StringComparer.Ordinal)),
                $"Points handshake advertised unexpected capabilities {phase} for {scope}.");
        }

        await CheckHandshake(handshake, candidate.Generation, "before installation", []);
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var (prepared, callbacks, sources) = await AdmissionPreparation(f, native);
        var install = prepared.StageInstallation(callbacks, sources)!;
        Check(install.Configure(_ => { }), "Configure the first-use installation.");
        await CheckHandshake(handshake, candidate.Generation, "after configuration", []);
        Check(install.TryActivate(), "Activate the first-use installation.");
        Check(native.InstallBusiness(install) is { IsCurrent: true }, "Native routes to the installed business owner.");
        using var nativeHandshake = new HostBridgeDispatcher("points-first-use-native", () => native.Generation,
            additionalCapabilities: () => native.Read(owner => owner.AdditionalHostCapabilities, (IReadOnlyList<string>)[]));
        await CheckHandshake(nativeHandshake, native.Generation, "after activation", expectedCapabilities);

        var context = f.Original.Host!.CurrentContext;
        Check(context is not null, "The installed Points owner has a current account context.");
        var installationGeneration = native.Generation;
        var redeemBody = new { schemaVersion = 1, requestId = Guid.NewGuid().ToString(), itemId, expectedPrice = 1200 };
        var syncBody = new { schemaVersion = 1 };
        async Task<BridgeEnvelope> Write(string capability, object body, long generation) =>
            (await native.DispatchAsync(BridgeEnvelope.Request(capability, Id(), generation, body, context))).Response;

        if (scope == "profile.read")
        {
            var reply = (await native.DispatchAsync(BridgeEnvelope.Request(PointsReadSummary, Id(), native.Generation,
                new { schemaVersion = 1 }, context))).Response;
            Check(reply.Status == BridgeResponseStatuses.Ok && reply.AccountContext == context &&
                reply.Payload.GetProperty("balance").GetInt64() == 250 && Volatile.Read(ref summaryRequests) == 1,
                $"The installed owner must return the Points summary exactly once (status: {reply.Status}, error: {reply.Error?.Code}).");
        }
        else
        {
            var redeem = await Write(PointsRedeem, redeemBody, installationGeneration);
            Check(redeem.Status == BridgeResponseStatuses.Ok && redeem.AccountContext == context &&
                redeem.Payload.GetProperty("redemptionId").GetInt64() == 15,
                $"The original installation session redeems points (status: {redeem.Status}, error: {redeem.Error?.Code}).");
            var sync = await Write(PointsSyncScm, syncBody, installationGeneration);
            Check(sync.Status == BridgeResponseStatuses.Ok && sync.AccountContext == context &&
                sync.Payload.GetProperty("state").GetString() == "ok",
                $"The original installation session syncs SCM points (status: {sync.Status}, error: {sync.Error?.Code}).");
            Check(Volatile.Read(ref redemptionRequests) == 1 && Volatile.Read(ref syncRequests) == 1,
                "Each original session write reached transport exactly once.");
        }

        await Finish(install.SealAndDrainAsync());
        await CheckHandshake(handshake, candidate.Generation, "after sealing requests", []);
        Check(await Finish(install.RetireAsync()), "Retire the first-use installation.");
        await CheckHandshake(handshake, candidate.Generation, "after retirement", []);
        if (scope == "profile.write")
        {
            var redeem = await Write(PointsRedeem, redeemBody, native.Generation);
            var sync = await Write(PointsSyncScm, syncBody, native.Generation);
            Check(redeem.Status != BridgeResponseStatuses.Ok && sync.Status != BridgeResponseStatuses.Ok,
                "The retired installation refuses both Points writes.");
            Check(Volatile.Read(ref redemptionRequests) == 1 && Volatile.Read(ref syncRequests) == 1,
                "Neither retired Points write reached transport.");
        }
    }
}
