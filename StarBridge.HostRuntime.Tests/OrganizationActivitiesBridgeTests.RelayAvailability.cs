using System.Net;
using System.Net.Http;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task LateColdAvailabilityCancelsReplacementScopeAsync()
    {
        foreach (var (status, blocked) in new[]
        {
            (HttpStatusCode.NotFound, "activities.upgradeRequired"),
            (HttpStatusCode.ServiceUnavailable, "activities.unavailable")
        })
        {
            using var fixture = new Fixture(profileRead: false);
            await using var pipe = await ActivityPipe.StartAsync(fixture);
            var entered = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var probes = 0;
            var inboxReads = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                if (request.RequestUri!.AbsolutePath == "/api/notifications")
                {
                    ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: false);
                    Interlocked.Increment(ref inboxReads);
                    return Response(new NotificationInboxContract(OrdinaryInboxRows(), 2, 0, PollTime));
                }
                ExpectRequest(request, HttpMethod.Get, ActivityPath);
                if (Interlocked.Increment(ref probes) == 1)
                {
                    entered.TrySetResult(token);
                    // The relay can deliver headers even after the replaced scope is cancelled.
                    await release.Task.WaitAsync(pipe.Token);
                }
                return Response(new { code = "ACTIVITIES_UNAVAILABLE" }, status);
            };

            async Task<string> RegisterAsync(string type, bool openIntent = false) =>
                Ok(await pipe.RoundTripAsync(Scope, openIntent
                    ? (object)new { schemaVersion = 1, scopeType = type, scopeId = CommunityCode, openIntent }
                    : new { schemaVersion = 1, scopeType = type, scopeId = CommunityCode }))
                    .GetProperty("scopeRef").GetString()!;
            Task<BridgeEnvelope> ReadScopeAsync(string scopeRef) => pipe.RoundTripAsync(Read, new { schemaVersion = 1, scopeRef });

            var firstRef = await RegisterAsync("COMMUNITY");
            var firstRead = await pipe.SendAsync(Read, new { schemaVersion = 1, scopeRef = firstRef });
            string replacementRef;
            try
            {
                var originalToken = await entered.Task.WaitAsync(pipe.Token);
                replacementRef = await RegisterAsync("OFFICIAL_FLEET");
                Check(replacementRef != firstRef && originalToken.IsCancellationRequested && probes == 1,
                    "changing windows replaces the pending scope while the first probe awaits its response");
            }
            finally { release.TrySetResult(); }

            Error(await pipe.ReceiveAsync(firstRead), blocked);
            Check(!fixture.Host.HasAttachedActivities, "late availability failure leaves the module detached");
            Error(await ReadScopeAsync(replacementRef), blocked);
            Error(await ReadScopeAsync(await RegisterAsync("COMMUNITY")), blocked);
            Check(probes == 1, "the replacement scope and ordinary registration cannot send another activity GET");

            var reopened = await RegisterAsync("OFFICIAL_FLEET", openIntent: true);
            Error(await ReadScopeAsync(reopened), blocked);
            Error(await ReadScopeAsync(reopened), blocked);
            Check(probes == (status == HttpStatusCode.ServiceUnavailable ? 2 : 1),
                "explicit open permits one new probe only for a confirmed closure");

            var inbox = Ok(await pipe.RoundTripAsync(ReadInbox, new { schemaVersion = 1 }));
            var items = inbox.GetProperty("items").EnumerateArray().ToArray();
            Check(inboxReads == 1 && items.Length == 2 && items.All(item => item.GetProperty("category").ValueEquals("safety")),
                "the ordinary inbox still works on the same pipe without the activity header");
        }
    }

    private static async Task UnsupportedAvailabilityIsScopedToAccountSessionAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        var probes = 0;
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            Interlocked.Increment(ref probes);
            return Response(null, HttpStatusCode.NotFound);
        };

        async Task ConfirmUnsupportedAsync(int expectedProbes)
        {
            var scopeRef = await fixture.OpenAsync();
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), "activities.upgradeRequired");
            Check(probes == expectedProbes, "the first registered scope of each account session probes exactly once");
            var reopened = await fixture.OpenAsync(openIntent: true);
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = reopened }), "activities.upgradeRequired");
            Check(probes == expectedProbes, "unsupported evidence suppresses even an explicit open in the same session");
        }

        await ConfirmUnsupportedAsync(1);
        fixture.ChangeAccount();
        await ConfirmUnsupportedAsync(2);
        fixture.ChangeAccount("fixture-owner");
        await ConfirmUnsupportedAsync(3);
        fixture.RetireSession();
        fixture.ChangeAccount("fixture-owner");
        await ConfirmUnsupportedAsync(4);
    }

    private static async Task LateColdAvailabilityCannotDetachNewOwnerAsync()
    {
        foreach (var (status, recreateSession) in new[]
        {
            (HttpStatusCode.NotFound, false),
            (HttpStatusCode.ServiceUnavailable, true)
        })
        {
            using var fixture = new Fixture(profileRead: false);
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var probes = 0;
            fixture.Wire.Send = async (request, _) =>
            {
                ExpectRequest(request, HttpMethod.Get, ActivityPath);
                if (Interlocked.Increment(ref probes) != 1) return Response(Activities(true));
                entered.TrySetResult();
                await release.Task.WaitAsync(deadline.Token);
                return Response(null, status);
            };

            var oldRef = await fixture.OpenAsync();
            var oldRead = fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = oldRef });
            string newRef;
            try
            {
                await entered.Task.WaitAsync(deadline.Token);
                if (recreateSession)
                {
                    fixture.RetireSession();
                    fixture.ChangeAccount("fixture-owner");
                }
                else fixture.ChangeAccount();
                newRef = await fixture.OpenAsync();
            }
            finally { release.TrySetResult(); }

            Error(await oldRead.WaitAsync(deadline.Token), BridgeErrorCodes.StaleGeneration);
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = newRef }));
            Check(probes == 2 && fixture.Host.HasAttachedActivities,
                "the old relay evidence cannot cancel the new owner's registered probe");
        }
    }
}
