using System.Diagnostics;
using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

internal static partial class DailySignBridgeTests
{
    private const string SignId = "00000000-0000-0000-0000-000000000001";
    private const string Day = "2030-01-02";
    private const string ServerTime = "2030-01-01T16:04:00Z";
    private const string Subject = "synthetic-daily-sign-account";
    private const string Access = "synthetic-daily-sign-access";
    private static readonly object ReadBody = new { schemaVersion = 1 };
    private static readonly object DetailBody = new { schemaVersion = 1, signId = SignId };
    private static readonly object DrawBody = new { schemaVersion = 1, expectedDay = Day };

    internal static readonly (string, Func<Task>)[] Cases =
    [
        ("Daily sign four methods, bridge capabilities and wire validation", ReadAndWire),
        ("Daily sign response errors and reauthentication", Errors),
        ("Daily sign inactive account modes make no requests", SignedOut),
        ("Daily sign catalog parity, deterministic selection and local facts", CatalogAndFacts),
        ("Daily sign pending vehicle and privacy-safe fallbacks", PendingVehicle),
        ("Daily sign unreadable hangar selects a vehicle without ownership facts", UnreadableHangarVehicle),
        ("Daily sign identical write replay and cross-day readback", WriteRecovery),
        ("Daily sign same-session draw single flight and generation fencing", ConcurrentDraw),
        ("Daily sign empty or truncated committed write replies are replayed", TruncatedWrites),
        ("Daily sign vehicle read-back adopts only the same sign", VehicleReadBackSameSign),
        ("Daily sign logout, same-account reconnect and local mode discard late replies", LateReplies),
        ("Daily sign ship keys come from the generated table, not a host case rule", TableKeys),
        ("Daily sign today's ride only picks ships already flyable in the game", FlyableOnly),
        ("Daily sign real ship pool matches the catalog's flyable status", FlyableRealData),
        ("Daily sign draw keeps lane retirement pending until its write exits", DrawHoldsLaneUntilWriteExits),
        ("Daily sign stuck write is cancelled when the lane retires", StuckDrawDrainsOnRetirement),
        ("Daily sign installed first-use business reaches the four methods", FirstUseBusinessOwnerTests.DailySignInstalled)
    ];

    internal static async Task<int> RunAsync()
    {
        var failures = 0;
        foreach (var (name, test) in Cases)
        {
            try { await test(); Console.WriteLine("PASS " + name); }
            catch (Exception error) { failures++; Console.Error.WriteLine("FAIL " + name + ": " + error); }
        }
        Console.WriteLine($"Daily sign: {Cases.Length - failures} passed, {failures} failed.");
        return failures == 0 ? 0 : 1;
    }

    private static async Task ReadAndWire()
    {
        using var f = new Fixture();
        const string probabilities = """
            {"schemaVersion":1,"wordbookVersion":59,"rarities":[{"key":"iron","percent":100}],
             "nonQuantumFortunes":[{"key":"blessing","percent":100}],
             "quantumFortunes":[{"key":"super-lucky","percent":50},{"key":"super-unlucky","percent":50}]}
            """;
        f.Answer(_ => Success());
        f.Answer(_ => Success(Sign(blank: true)));
        f.Answer(call => Success(Sign(), call.OperationId));
        f.Answer(_ => Response(HttpStatusCode.OK, probabilities));
        var read = await f.Send("read", ReadBody);
        Status(read, "ok");
        Check(read.GetProperty("sign").ValueKind == JsonValueKind.Null &&
            Text(read.GetProperty("time"), "beijingDate") == Day, "not drawn has null sign and server time");
        var detail = await f.Send("detail", DetailBody);
        Status(detail, "ok");
        Check(Text(detail.GetProperty("sign"), "signId") == SignId &&
            detail.GetProperty("sign").GetProperty("outcome").GetProperty("luckyNumber").ValueKind == JsonValueKind.Null,
            "detail preserves a blank sign");
        var draw = await f.Send("draw", DrawBody);
        Status(draw, "ok");
        Check(Text(draw.GetProperty("sign"), "signId") == SignId, "draw returns the saved sign");
        var odds = await f.Send("probabilities", ReadBody);
        Status(odds, "ok");
        Check(odds.GetProperty("sign").ValueKind == JsonValueKind.Null && odds.GetProperty("time").ValueKind == JsonValueKind.Null &&
            JsonNode.DeepEquals(JsonNode.Parse(odds.GetProperty("probabilities").GetRawText()), JsonNode.Parse(probabilities)),
            "probabilities pass through the full response");
        f.Routes("read", "detail", "draw", "probabilities");
        f.Calls[0].Fields("schemaVersion");
        f.Calls[1].Fields("schemaVersion", "signId");
        f.Calls[2].Fields("schemaVersion", "operationId", "expectedDay", "hasLocalHangar");
        Check(!f.Calls[2].Body.GetProperty("hasLocalHangar").GetBoolean(), "empty machine sends only a false hangar bit");
        f.Calls[3].Fields("schemaVersion");
        Status(await f.Send("draw", new { schemaVersion = 1, expectedDay = Day, eligibleTargets = Array.Empty<object>() }),
            "failed", "DAILY_SIGN_INVALID_REQUEST");
        Status(await f.Send("detail", new { schemaVersion = 1, signId = "invalid" }), "failed", "DAILY_SIGN_INVALID_REQUEST");
        f.Routes("read", "detail", "draw", "probabilities");

        foreach (var dynamic in new[] { false, true })
        {
            using var dispatcher = new HostBridgeDispatcher("daily-sign-test", () => 1,
                additionalCapabilities: dynamic ? () => DailySignBridgeRequestNames.Methods : null,
                capabilities: dynamic ? null : AccountBridgeRuntime.AdvertisedCapabilities);
            var hello = await dispatcher.DispatchAsync(BridgeEnvelope.Request("host.hello", "daily-sign-hello", 0,
                new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }));
            var advertised = hello.Response.Payload.GetProperty("hostCapabilities").EnumerateArray().Select(e => e.GetString());
            Check(DailySignBridgeRequestNames.Methods.All(name => advertised.Contains(name)), "hello exposes the four methods");
        }
    }

    private static async Task Errors()
    {
        using var f = new Fixture();
        f.Answer(_ => Response(HttpStatusCode.NotFound, "<html>missing route</html>"));
        f.Answer(_ => Error(HttpStatusCode.NotFound, "DAILY_SIGN_NOT_FOUND"));
        f.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_AUTHORITY_UNAVAILABLE"));
        f.Answer(_ => Error(HttpStatusCode.Forbidden, "ACTIVITIES_SCOPE_REQUIRED"));
        f.Answer(_ => throw new HttpRequestException("Synthetic transport failure."));
        f.Answer(_ => throw new TaskCanceledException("Synthetic transport timeout."));
        f.Answer(_ => Response(HttpStatusCode.OK, """{"schemaVersion":1,"time":{},"sign":null}"""));
        f.Answer(_ => Response(HttpStatusCode.OK, """{"schemaVersion":1,"schemaVersion":1,"time":{},"sign":null}"""));
        Status(await f.Send("read", ReadBody), "unsupported");
        Status(await f.Send("detail", DetailBody), "failed", "DAILY_SIGN_NOT_FOUND");
        Status(await f.Send("read", ReadBody), "unavailable", "ACTIVITY_AUTHORITY_UNAVAILABLE");
        Status(await f.Send("read", ReadBody), "failed", "ACTIVITIES_SCOPE_REQUIRED");
        Status(await f.Send("read", ReadBody), "unavailable");
        Status(await f.Send("read", ReadBody), "unavailable");
        Status(await f.Send("read", ReadBody), "failed", "DAILY_SIGN_INVALID_RESPONSE");
        Status(await f.Send("read", ReadBody), "failed", "DAILY_SIGN_INVALID_RESPONSE");

        using var unauthorized = new Fixture(refresh: true);
        unauthorized.Answer(_ => Error(HttpStatusCode.Unauthorized, "ACTIVITIES_UNAUTHENTICATED"));
        Status(await unauthorized.Send("read", ReadBody), "failed", "ACTIVITIES_UNAUTHENTICATED");
        Check(unauthorized.Refreshes == 1 && unauthorized.Host.CurrentContext is null &&
            unauthorized.Host.Generation == 8, "401 follows guarded refresh and retires the rejected session");
    }

    private static async Task SignedOut()
    {
        using var offline = new Fixture(signedIn: false);
        using var local = new Fixture();
        using var legacy = new Fixture(signedIn: false, legacy: true);
        Check(local.Host.StopSessionLoopsForLocalMode(local.Host.Generation), "entered local-mode session state");
        Check(legacy.Host.CurrentContext is not null, "legacy account is actually present");
        foreach (var f in new[] { offline, local, legacy })
        {
            Status(await f.Send("read", ReadBody), "signedOut");
            Status(await f.Send("detail", DetailBody), "signedOut");
            Status(await f.Send("draw", DrawBody), "signedOut");
            Status(await f.Send("probabilities", ReadBody), "signedOut");
            f.Routes();
            Check(f.Refreshes == 0, "inactive account states never call OAuth");
        }
    }

    private static async Task CatalogAndFacts()
    {
        // Embedded samples from HK ships-v1.json, joined with the bundled TSV source fields.
        var expected = new (string Key, string? Tag)[]
        {
            ("catalog-100i", null), ("catalog-325a", "combat"), ("catalog-350r", "competition"),
            ("catalog-600iexplorer", "exploration"), ("catalog-890jump", "exploration"), ("catalog-santokyāi", "combat")
        };
        Check(Catalog.All.Select(ship => (ship.Key, ship.GameplayTag)).SequenceEqual(expected), "HK catalog keys and role tags");
        Check(Catalog.ForHangarShip(Owned(" 890-JUMP "))?.Key == "catalog-890jump" &&
            Catalog.ForHangarShip(Owned("bad\tname")) is null && Catalog.ForHangarShip(Owned("Unknown 1")) is null,
            "spacing and punctuation variants find the row; unknown names find nothing");

        using var f = new Fixture(withLocalHangar: true);
        f.Save(("890 Jump", "Dec 30, 2029"), ("325a", "2029-12-31"), ("325a", "2030年1月1日"), ("350r", "unknown"));
        foreach (var (key, owned, acquired, days, newest, largest) in new (string, bool, string?, int?, bool, bool)[]
        {
            ("catalog-890jump", true, "2029-12-30", 3, false, true),
            ("catalog-325a", true, "2030-01-01", 1, true, false),
            ("catalog-350r", true, null, null, false, false),
            ("catalog-100i", false, null, null, false, false)
        })
        {
            f.Answer(_ => Success(Sign(key: key)));
            var facts = (await f.Send("read", ReadBody)).GetProperty("sign").GetProperty("vehicleFacts");
            var actualDays = facts.GetProperty("daysOwned");
            Check(facts.GetProperty("owned").GetBoolean() == owned && Text(facts, "acquiredDate") == acquired &&
                (days.HasValue ? actualDays.GetInt32() == days : actualDays.ValueKind == JsonValueKind.Null) &&
                facts.GetProperty("newestOwned").GetBoolean() == newest &&
                facts.GetProperty("largestOwned").GetBoolean() == largest, "facts use local inventory and Beijing date");
        }
    }

    private static async Task PendingVehicle()
    {
        using var f = new Fixture(withLocalHangar: true);
        f.Save(("890 Jump", null), ("325a", null), ("325a", null));
        async Task Pick(Fixture fixture, ulong seed, string tag, string expected, string method = "read")
        {
            fixture.Answer(call => Success(Sign(seed: seed, tag: tag), call.OperationId));
            fixture.Answer(call =>
            {
                Check(call.Route == "vehicle" && Text(call.Body, "shipKey") == expected &&
                    Text(call.Body, "expectedDay") == Day && Text(call.Body, "signId") == SignId,
                    "deterministic selection commits the expected vehicle");
                call.Fields("schemaVersion", "operationId", "expectedDay", "signId", "shipKey");
                return Success(Sign(key: expected), call.OperationId);
            });
            var payload = method == "draw" ? DrawBody : method == "detail" ? DetailBody : ReadBody;
            Status(await fixture.Send(method, payload), "ok");
        }
        await Pick(f, 1, "combat", "catalog-890jump", "draw"); // 70% owned, skip the 40% filter.
        Check(f.Calls[0].Body.GetProperty("hasLocalHangar").GetBoolean(), "draw advertises mapped ownership");
        await Pick(f, 1, "combat", "catalog-890jump", "detail");
        await Pick(f, 0, "combat", "catalog-100i"); // 30% whole catalog.
        await Pick(f, 7, "combat", "catalog-325a"); // 40% intersects the owned pool.
        await Pick(f, 7, "support", "catalog-890jump"); // Empty intersection.
        using var empty = new Fixture();
        await Pick(empty, 1, "combat", "catalog-santokyāi"); // Empty owned pool.

        using var expired = new Fixture();
        expired.Answer(_ => Success(Sign(seed: 7, expires: ServerTime)));
        expired.Answer(_ => Success(Sign()));
        Status(await expired.Send("read", ReadBody), "ok");
        expired.Routes("read", "detail");

        foreach (var (httpStatus, code) in new[] {
            (HttpStatusCode.Conflict, "DAILY_SIGN_VEHICLE_CLOSED"), (HttpStatusCode.BadRequest, "ACTIVITIES_INVALID_REQUEST") })
        {
            using var fallback = new Fixture();
            using var output = new StringWriter();
            using var listener = new TextWriterTraceListener(output);
            Trace.Listeners.Add(listener);
            try
            {
                fallback.Answer(_ => Success(Sign(seed: 7)));
                fallback.Answer(_ => Error(httpStatus, code));
                fallback.Answer(_ => Success(Sign()));
                Status(await fallback.Send("read", ReadBody), "ok");
                fallback.Routes("read", "vehicle", "detail");
                listener.Flush();
                var log = output.ToString();
                Check(!log.Contains(Subject) && !log.Contains(Access) && !log.Contains(SignId), "logs omit private values");
                if (httpStatus == HttpStatusCode.BadRequest)
                    Check(log.Contains("Daily sign vehicle rejected"), "unknown ship logs a fixed warning");
            }
            finally { Trace.Listeners.Remove(listener); }
        }
    }

    private static async Task WriteRecovery()
    {
        using var f = new Fixture();
        f.Answer(_ => throw new HttpRequestException("Synthetic lost response."));
        f.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN"));
        f.Answer(_ => Success(Sign()));
        Status(await f.Send("draw", DrawBody), "ok");
        f.Routes("draw", "draw", "read");
        SameWrite(f.Calls[0], f.Calls[1]);

        using var recorded = new Fixture();
        recorded.Answer(_ => throw new TaskCanceledException("Synthetic timed-out write."));
        recorded.Answer(call => Success(Sign(), call.OperationId));
        Status(await recorded.Send("draw", DrawBody), "ok");
        recorded.Routes("draw", "draw");
        SameWrite(recorded.Calls[0], recorded.Calls[1]);

        using var vehicle = new Fixture();
        vehicle.Answer(_ => Success(Sign(seed: 7)));
        vehicle.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN"));
        vehicle.Answer(_ => throw new HttpRequestException("Synthetic lost response."));
        vehicle.Answer(_ => Success(Sign()));
        Status(await vehicle.Send("read", ReadBody), "ok");
        vehicle.Routes("read", "vehicle", "vehicle", "read");
        SameWrite(vehicle.Calls[1], vehicle.Calls[2]);

        using var terminal = new Fixture();
        foreach (var code in new[] { "ACTIVITY_WRITE_NOT_STARTED", "ACTIVITY_WRITE_ROLLED_BACK" })
        {
            terminal.Answer(_ => Error(HttpStatusCode.ServiceUnavailable, code));
            Status(await terminal.Send("draw", DrawBody), "unavailable", code);
        }
        terminal.Answer(_ => Error(HttpStatusCode.Conflict, "ACTIVITY_OPERATION_CONFLICT"));
        Status(await terminal.Send("draw", DrawBody), "failed", "ACTIVITY_OPERATION_CONFLICT");
        terminal.Answer(_ => Error(HttpStatusCode.Conflict, "DAILY_SIGN_DAY_MISMATCH"));
        terminal.Answer(_ => Success());
        var current = await terminal.Send("draw", new { schemaVersion = 1, expectedDay = "2030-01-01" });
        Status(current, "ok", "DAILY_SIGN_DAY_MISMATCH");
        Check(current.GetProperty("sign").ValueKind == JsonValueKind.Null && Text(current.GetProperty("time"), "beijingDate") == Day,
            "cross-day uses the current day's state and clock");
        terminal.Routes("draw", "draw", "draw", "draw", "read");
    }

    private static async Task ConcurrentDraw()
    {
        using var f = new Fixture();
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Answer(async (call, token) =>
        {
            entered.TrySetResult();
            await release.Task.WaitAsync(token);
            return Success(Sign(), call.OperationId);
        });
        var first = f.Send("draw", DrawBody);
        try
        {
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var second = f.Send("draw", DrawBody);
            Check(!second.IsCompleted, "second draw waits for the in-flight task");
            release.TrySetResult();
            Status(await first, "ok");
            Status(await second, "ok");
            f.Routes("draw");
        }
        finally { release.TrySetResult(); }

        var reading = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var finishRead = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Answer(async (_, token) =>
        {
            using var registration = token.Register(() => cancelled.TrySetResult());
            reading.TrySetResult();
            await finishRead.Task; // Simulate a handler delivering an obsolete response despite cancellation.
            return Success(Sign());
        });
        var old = f.Dispatch("read", ReadBody);
        try
        {
            await reading.Task.WaitAsync(TimeSpan.FromSeconds(5));
            f.SwitchAccount();
            await cancelled.Task.WaitAsync(TimeSpan.FromSeconds(5));
            finishRead.TrySetResult();
            var response = await old;
            Check(response.Error?.Code == "dailySign.account_changed" &&
                !response.Payload.GetRawText().Contains(SignId), "old owner response is discarded");
            Check(f.Host.CurrentContext?.Subject == "synthetic-replacement", "replacement owner is current");
            f.Routes("draw", "read");
        }
        finally { finishRead.TrySetResult(); }
    }

    private static void SameWrite(Call first, Call second)
    {
        Check(first.OperationId is { Length: > 0 and <= 128 } id && id.All(c => char.IsAsciiLetterOrDigit(c) || c == '-') &&
            first.Body.GetRawText() == second.Body.GetRawText(), "replay has identical encoded operation ID and payload");
    }

    private static string? Text(JsonElement node, string field) => node.GetProperty(field).GetString();

    private static void Status(JsonElement payload, string status, string? error = null) =>
        Check(payload.GetProperty("schemaVersion").GetInt32() == 1 && Text(payload, "status") == status &&
            Text(payload, "errorCode") == error, $"expected {status} with {error ?? "null"}");

    private static void Check(bool valid, string explanation)
    {
        if (!valid) throw new InvalidOperationException("Daily sign: " + explanation);
    }
}
