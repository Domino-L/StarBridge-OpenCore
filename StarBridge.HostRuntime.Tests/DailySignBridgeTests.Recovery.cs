using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Ships;
using StarBridge.HostRuntime.Account;

// W5A review R1 regressions: committed writes with unusable bodies, cross-day vehicle read-back,
// late replies after logout / same-account reconnect / local mode, and generator-identical ship keys.
internal static partial class DailySignBridgeTests
{
    private static async Task UnreadableHangarVehicle()
    {
        foreach (var method in new[] { "draw", "read", "detail" })
        {
            using var f = new Fixture(withLocalHangar: true);
            f.CorruptHangar();
            f.Answer(call => Success(Sign(seed: 1, tag: "combat"), call.OperationId));
            f.Answer(call =>
            {
                Check(call.Route == "vehicle" && Text(call.Body, "shipKey") == "catalog-santokyāi",
                    "unreadable hangar selects from the full catalog as an empty hangar would");
                return Success(Sign(key: "catalog-santokyāi"), call.OperationId);
            });
            var body = method == "draw" ? DrawBody : method == "detail" ? DetailBody : ReadBody;
            var reply = await f.Send(method, body);
            Status(reply, "ok");
            f.Routes(method, "vehicle");
            Check(reply.GetProperty("sign").GetProperty("vehicleFacts").ValueKind == JsonValueKind.Null,
                "unreadable ownership stays unknown after selecting a vehicle");
            if (method == "draw")
                Check(!f.Calls[0].Body.GetProperty("hasLocalHangar").GetBoolean(),
                    "unreadable hangar does not advertise ownership");
        }

        var emptyCatalog = new DailySignShipCatalog(null, new ShipPresentationCatalog(null, null).Find);
        using var missing = new Fixture(withLocalHangar: true, catalog: emptyCatalog);
        missing.CorruptHangar();
        missing.Answer(call => Success(Sign(seed: 1), call.OperationId));
        var pending = await missing.Send("draw", DrawBody);
        Status(pending, "ok");
        missing.Routes("draw");
        Check(Text(pending.GetProperty("sign").GetProperty("vehicle"), "state") == "PENDING_LOCAL" &&
            pending.GetProperty("sign").GetProperty("vehicleFacts").ValueKind == JsonValueKind.Null &&
            !missing.Calls[0].Body.GetProperty("hasLocalHangar").GetBoolean(),
            "missing ship data preserves pending selection and unknown ownership");
    }

    // An unknown write result is sent once more with the same operation; the brake
    // answers that second attempt, and the read-back, on this computer.
    internal static async Task BlockedDraw()
    {
        using var f = new Fixture();
        f.Answer(_ => ScmBlockTests.Blocked());
        Status(await f.Send("draw", DrawBody), "unavailable");
        f.Routes("draw");
    }

    private static async Task TruncatedWrites()
    {
        foreach (var body in new[] { "", """{"schemaVersion":1,"time":{"serverTime":"2030-""" })
        {
            using var f = new Fixture();
            f.Answer(_ => Response(HttpStatusCode.OK, body));
            f.Answer(call => Success(Sign(), call.OperationId));
            Status(await f.Send("draw", DrawBody), "ok");
            f.Routes("draw", "draw");
            SameWrite(f.Calls[0], f.Calls[1]);

            using var twice = new Fixture();
            twice.Answer(_ => Response(HttpStatusCode.OK, body));
            twice.Answer(_ => Response(HttpStatusCode.OK, body));
            twice.Answer(_ => Success(Sign()));
            Status(await twice.Send("draw", DrawBody), "ok");
            twice.Routes("draw", "draw", "read");

            using var vehicle = new Fixture();
            vehicle.Answer(_ => Success(Sign(seed: 7)));
            vehicle.Answer(_ => Response(HttpStatusCode.OK, body));
            vehicle.Answer(call => Success(Sign(), call.OperationId));
            Status(await vehicle.Send("read", ReadBody), "ok");
            vehicle.Routes("read", "vehicle", "vehicle");
            SameWrite(vehicle.Calls[1], vehicle.Calls[2]);
        }

        // A read with an unusable body is not a write: no replay, plain invalid response.
        using var read = new Fixture();
        read.Answer(_ => Response(HttpStatusCode.OK, ""));
        Status(await read.Send("read", ReadBody), "failed", "DAILY_SIGN_INVALID_RESPONSE");
        read.Routes("read");
    }

    private static async Task VehicleReadBackSameSign()
    {
        const string otherId = "00000000-0000-0000-0000-000000000002";
        foreach (var readBack in new JsonObject?[] { OtherSign(otherId), null })
        {
            using var f = new Fixture();
            f.Answer(_ => Success(Sign(seed: 7)));
            f.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN"));
            f.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN"));
            f.Answer(_ => Success(readBack));
            f.Answer(call =>
            {
                Check(Text(call.Body, "signId") == SignId, "confirmation asks for the original sign");
                return Success(Sign());
            });
            var detail = await f.Send("detail", DetailBody);
            Status(detail, "ok");
            Check(Text(detail.GetProperty("sign"), "signId") == SignId, "detail never returns another day's sign");
            f.Routes("detail", "vehicle", "vehicle", "read", "detail");
        }

        // Same sign on read-back is adopted without a second detail call.
        using var same = new Fixture();
        same.Answer(_ => Success(Sign(seed: 7)));
        same.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN"));
        same.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN"));
        same.Answer(_ => Success(Sign()));
        Status(await same.Send("detail", DetailBody), "ok");
        same.Routes("detail", "vehicle", "vehicle", "read");
    }

    private static JsonObject OtherSign(string id)
    {
        var sign = Sign();
        sign["signId"] = id;
        return sign;
    }

    private static async Task LateReplies()
    {
        foreach (var change in new Action<Fixture>[] { f => f.Logout(), f => f.Reconnect(), f => f.Runtime.BlockFirstUseAccountRequests() })
        {
            using var f = new Fixture();
            var reading = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            f.Answer(async (_, _) =>
            {
                reading.TrySetResult();
                await finish.Task; // Deliberately ignores cancellation and answers late.
                return Success(Sign());
            });
            var pending = f.Dispatch("read", ReadBody);
            try
            {
                await reading.Task.WaitAsync(TimeSpan.FromSeconds(5));
                change(f);
                finish.TrySetResult();
                var response = await pending.WaitAsync(TimeSpan.FromSeconds(5));
                Check(!response.Payload.GetRawText().Contains(SignId) &&
                    !(response.Status == StarBridge.NativeBridge.BridgeResponseStatuses.Ok &&
                      response.Payload.TryGetProperty("sign", out var sign) && sign.ValueKind != JsonValueKind.Null),
                    "a late reply after the account changed is never delivered");
                f.Routes("read");
            }
            finally { finish.TrySetResult(); }
        }
    }

    // R2 P1: the draw starter keeps its lease until the HTTP write actually exits, so closing the request
    // lane (local mode) cannot report "drained" while a late /draw may still commit.
    private static async Task DrawHoldsLaneUntilWriteExits()
    {
        using var f = new Fixture();
        var writing = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Answer(async (call, _) =>
        {
            writing.TrySetResult();
            await finish.Task; // Ignores cancellation, like a write already on the wire.
            return Success(Sign(), call.OperationId);
        });
        var draw = f.Dispatch("draw", DrawBody);
        try
        {
            await writing.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var joiner = f.Dispatch("draw", DrawBody);
            var lane = (StarBridge.HostRuntime.Lifecycle.AsyncWorkRetirement)typeof(StarBridge.HostRuntime.AccountBridgeRuntime)
                .GetField("_requestRetirement", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
                .GetValue(f.Runtime)!;
            var closed = lane.Close();
            await joiner.WaitAsync(TimeSpan.FromSeconds(5)); // Joiners may leave on cancellation.
            await Task.Delay(200);
            Check(!closed.IsCompleted && !draw.IsCompleted, "lane retirement waits for the in-flight draw write");
            finish.TrySetResult();
            await closed.WaitAsync(TimeSpan.FromSeconds(5));
            var response = await draw.WaitAsync(TimeSpan.FromSeconds(5));
            Check(!response.Payload.GetRawText().Contains(SignId), "the late draw result is not delivered after retirement");
            f.Routes("draw");
        }
        finally { finish.TrySetResult(); }
    }

    // A stuck write that honours cancellation (the real socket handler does) does not hold local mode,
    // logout or window close hostage: closing the lane cancels it and drains promptly. Independently every
    // HK call carries a 10 s budget (OAuthPkceClient.DailySignTimeout) and only one call is in flight.
    private static async Task StuckDrawDrainsOnRetirement()
    {
        using var f = new Fixture();
        var writing = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Answer(async (_, token) =>
        {
            writing.TrySetResult();
            await Task.Delay(Timeout.Infinite, token);
            throw new InvalidOperationException("unreachable");
        });
        var draw = f.Dispatch("draw", DrawBody);
        await writing.Task.WaitAsync(TimeSpan.FromSeconds(5));
        var lane = (StarBridge.HostRuntime.Lifecycle.AsyncWorkRetirement)typeof(StarBridge.HostRuntime.AccountBridgeRuntime)
            .GetField("_requestRetirement", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
            .GetValue(f.Runtime)!;
        var started = System.Diagnostics.Stopwatch.StartNew();
        await lane.Close().WaitAsync(TimeSpan.FromSeconds(5));
        var response = await draw.WaitAsync(TimeSpan.FromSeconds(5));
        Check(started.Elapsed < TimeSpan.FromSeconds(5) && !response.Payload.GetRawText().Contains(SignId),
            "a stuck write is cancelled and the lane drains without waiting for the HK budget");
        f.Routes("draw");
    }

    private static Task TableKeys()
    {
        // JavaScript gives ΟΣ → ος (final sigma) and ᾳ → αι (full case mapping); .NET alone gives οσ and ᾳ.
        // The host must return the generator's keys unchanged instead of computing its own.
        var presentation = new ShipPresentationCatalog(null, "英文飞船名\t中文飞船名\t规格\t定位\t隐藏标签");
        // Key spelling only: every row counts as flyable here (the flyable rule has its own test).
        ShipPresentation Flyable(string name) => presentation.Find(name) with { DeliveryStatus = "flyable" };
        var catalog = new DailySignShipCatalog(KeyTable(("catalog-ος", "ΟΣ", null), ("catalog-αι", "ᾳ", "combat"),
            ("catalog-grossefire300i", "Große ﬁre 300i", null), ("catalog-a1", "A-1", null), ("catalog-a1b", "A 1", null)),
            Flyable);
        Check(catalog.ForHangarShip(Owned("ΟΣ"))?.Key == "catalog-ος", "final sigma key from the table");
        Check(catalog.ForHangarShip(Owned("ᾳ"))?.Key == "catalog-αι" &&
            catalog.ForHangarShip(Owned("ᾳ"))?.GameplayTag == "combat", "full case mapping key and tag from the table");
        Check(catalog.ForHangarShip(Owned("Große ﬁre 300i"))?.Key == "catalog-grossefire300i", "ß and ﬁ from the table");
        Check(catalog.ForHangarShip(Owned("A 1"))?.Key == "catalog-a1b" && catalog.ForHangarShip(Owned("A.1")) is null,
            "an exact name wins; a loose spelling shared by two rows matches neither");
        Check(new DailySignShipCatalog(null, presentation.Find).All.Count == 0 &&
            new DailySignShipCatalog("{\"ships\":[[1,2,3],[\"catalog-x\"]]}", presentation.Find).All.Count == 0,
            "a missing or malformed table yields an empty catalog");
        return Task.CompletedTask;
    }
}
