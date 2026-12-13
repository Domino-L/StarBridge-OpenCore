using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Settings;
using StarBridge.HostRuntime.Storage;
using StarBridge.NativeBridge;

// Bridge payloads use "omit null values". Replies whose Flutter adapter
// requires every key (null allowed) must still write the null keys. Each site
// is checked through the real serializer against a fixture that the Flutter
// test reads too: one reply with nulls ("empty") and one without ("filled").
// Values that differ per run (random ids, paths, clock times) are replaced by
// fixed samples before the comparison (user 11-23, bridge null-field audit).
internal static class BridgeNullFieldWireTests
{
    private static readonly string[] FixtureDirectory =
        ["StarBridge.Flutter", "test", "fixtures", "bridge-null-fields"];
    private static readonly DateTimeOffset Past = new(2025, 12, 30, 10, 0, 0, TimeSpan.Zero);

    internal static async Task Verify()
    {
        var mismatches = new List<string>();
        await LocalStatistics(mismatches);
        await StorageMigration(mismatches);
        await Presence(mismatches);
        Report(mismatches, "local statistics, data location and presence");
        KeepNullOptionsFollowTheBridgeOptions();
    }

    internal static async Task VerifyCommunities()
    {
        var mismatches = new List<string>();
        await RelayLogs(mismatches);
        Report(mismatches, "community log rows");
    }

    // KeepNulls copies BridgeProtocol.JsonOptions and changes one setting, so a
    // later change to the bridge options reaches it too.
    private static void KeepNullOptionsFollowTheBridgeOptions()
    {
        var field = typeof(BridgePayload).GetField("KeepNullOptions",
            System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static)
            ?? throw new InvalidOperationException("KeepNulls options are not a cached static field.");
        var keep = (JsonSerializerOptions)field.GetValue(null)!;
        Check(ReferenceEquals(keep, field.GetValue(null)), "KeepNulls options are built once");
        var bridge = BridgeProtocol.JsonOptions;
        // Use both once so both are read-only, then compare every public setting.
        JsonSerializer.Serialize(new { probe = (string?)null }, bridge);
        BridgePayload.KeepNulls(new { probe = (string?)null });
        Check(bridge.DefaultIgnoreCondition == System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull &&
            keep.DefaultIgnoreCondition == System.Text.Json.Serialization.JsonIgnoreCondition.Never, "only nulls are handled differently");
        foreach (var property in typeof(JsonSerializerOptions).GetProperties())
        {
            if (property.Name is nameof(JsonSerializerOptions.DefaultIgnoreCondition) || property.GetIndexParameters().Length > 0)
                continue;
            object? a = property.GetValue(bridge), b = property.GetValue(keep);
            var same = a is System.Collections.IEnumerable left && a is not string && b is System.Collections.IEnumerable right
                ? left.Cast<object?>().SequenceEqual(right.Cast<object?>())
                : Equals(a, b);
            Check(same, "KeepNulls options differ from the bridge options in " + property.Name);
        }
        Console.WriteLine("PASS bridge null fields: KeepNulls copies the bridge options and changes only null handling");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private static void Report(List<string> mismatches, string sites)
    {
        if (mismatches.Count > 0)
        {
            foreach (var line in mismatches) Console.WriteLine(line);
            throw new InvalidOperationException("Bridge null-field wire differs from the shared fixture.");
        }
        Console.WriteLine("PASS bridge null fields: " + sites + " keep null keys on the wire");
    }

    private static async Task LocalStatistics(List<string> mismatches)
    {
        using (var f = new LocalGameplayTimeTests.Fixture())
        {
            using var d = new LocalStatisticsChoiceBridgeDispatcher(f.Stats, () => 1);
            var filled = await Send(d, LocalStatisticsChoiceBridgeDispatcher.ReadRequest);
            f.Mode = (false, f.Mode.Generation + 1);
            var empty = await Send(d, LocalStatisticsChoiceBridgeDispatcher.ReadRequest);
            Compare(mismatches, "local-statistics-choice", empty, filled);
        }
        using (var f = new LocalGameplayTimeTests.Fixture())
        {
            Backup(f, "a.log", Past, 60);
            using var d = new LocalStatisticsChoiceBridgeDispatcher(f.Stats, () => 1);
            var empty = await Send(d, LocalStatisticsChoiceBridgeDispatcher.ResetPreviewRequest);
            f.RecordFive();
            var preview = await Scan(d);
            await Send(d, LocalStatisticsChoiceBridgeDispatcher.HistoryConfirmRequest,
                new { schemaVersion = 1, previewId = preview.GetProperty("previewId").GetString() });
            var filled = await Send(d, LocalStatisticsChoiceBridgeDispatcher.ResetPreviewRequest);
            Compare(mismatches, "local-statistics-reset", empty, filled);
        }
        using (var f = new LocalGameplayTimeTests.Fixture())
        {
            Backup(f, "a.log", Past, 60);
            using var d = new LocalStatisticsChoiceBridgeDispatcher(f.Stats, () => 1);
            var empty = await Send(d, LocalStatisticsChoiceBridgeDispatcher.HistoryReadRequest);
            f.Allow();
            var preview = await Scan(d);
            var filled = await Send(d, LocalStatisticsChoiceBridgeDispatcher.HistoryConfirmRequest,
                new { schemaVersion = 1, previewId = preview.GetProperty("previewId").GetString() });
            Compare(mismatches, "local-statistics-history", empty, filled);
        }
    }

    private static async Task StorageMigration(List<string> mismatches)
    {
        var fixture = Path.Combine(Path.GetTempPath(), "starbridge-null-wire-" + Guid.NewGuid().ToString("N"));
        var bootstrap = Path.Combine(fixture, "bootstrap");
        var source = Path.Combine(fixture, "source");
        var target = Path.Combine(fixture, "destination");
        Directory.CreateDirectory(bootstrap);
        Directory.CreateDirectory(source);
        File.WriteAllText(Path.Combine(bootstrap, StorageRootLocator.FileName), source);
        try
        {
            string? picked = null;
            var selection = new StorageMigrationSelection(bootstrap, () => source,
                _ => Task.FromResult(picked), (_, _, _) => throw new InvalidOperationException("No handoff expected."));
            var store = new StorageMigrationResultStore(bootstrap);
            using var dispatcher = new StorageMigrationBridgeDispatcher(selection, () => 1, store);
            var resultEmpty = await Send(dispatcher, StorageMigrationBridgeDispatcher.ResultRequest);
            var chooseEmpty = await Send(dispatcher, StorageMigrationBridgeDispatcher.ChooseRequest);
            picked = target;
            var chooseFilled = await Send(dispatcher, StorageMigrationBridgeDispatcher.ChooseRequest);
            File.WriteAllText(Path.Combine(bootstrap, StorageMigrationPlanFile.ResultName), JsonSerializer.Serialize(new
            {
                schemaVersion = 1, nonce = Guid.NewGuid().ToString("N"), state = "migrated", source, destination = target,
                completedAt = DateTimeOffset.UtcNow,
            }));
            var resultFilled = await Send(dispatcher, StorageMigrationBridgeDispatcher.ResultRequest);
            Compare(mismatches, "data-location-result", resultEmpty, resultFilled);
            Compare(mismatches, "data-location-choose", chooseEmpty, chooseFilled);
        }
        finally { Directory.Delete(fixture, recursive: true); } // Only this newly-created isolated fixture.
    }

    private static async Task Presence(List<string> mismatches)
    {
        var root = Directory.CreateTempSubdirectory("starbridge-null-wire-presence-").FullName;
        try
        {
            var store = new PresenceVisibilityStore(root);
            var owner = new BridgeAccountContext("test", "scm", "first");
            int? observed = 1;
            using var bridge = new PresenceVisibilityBridge(store, () => (owner, 1),
                async (_, _, change, token) => { await change(token); return true; },
                (_, _, mode, _) => Task.FromResult(mode), () => true, () => observed);
            async Task<JsonElement> Read() => Ok(await bridge.DispatchAsync(BridgeEnvelope.Request("presence.read",
                Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 }, owner)));
            var filled = await Read();
            observed = null;
            var empty = await Read();
            Compare(mismatches, "presence-read", empty, filled);
        }
        finally { Directory.Delete(root, true); } // Only this newly-created isolated fixture.
    }

    private static async Task RelayLogs(List<string> mismatches)
    {
        object Row(string id, DateTimeOffset? at) => new
        {
            id, version = new string('a', 64), timestamp = at, endTimestamp = at?.AddMinutes(5),
            type = "成员", title = "成员加入", detail = "Visible detail", occurrenceCount = 1
        };
        object Page(object row) => new
        {
            schemaVersion = 1, membershipModelVersion = 2, code = "A", name = "Organization A", canDelete = false,
            type = "All", query = "", offset = 0, next = (int?)null, totalCount = 1, matchedCount = 1,
            fetchedAt = "2026-09-07T00:00:00Z", items = new[] { row }
        };
        var page = Page(Row("timed-log", new DateTimeOffset(2026, 9, 6, 12, 0, 0, TimeSpan.Zero)));
        using var handler = new Handler(request => Task.FromResult(request.RequestUri!.AbsolutePath switch
        {
            "/api/fleets/directory" => Json(new
            {
                schemaVersion = 1, membershipModelVersion = 2, view = "mine", query = "", next = (string?)null,
                items = new[] { new { code = "A", name = "A", description = "", language = "", activeTime = "",
                    memberCount = 1, relationship = "owner", joinMode = "direct", actions = Array.Empty<string>(),
                    logoImageData = (string?)null } }
            }),
            "/api/fleets/logs" => Json(page),
            _ => new HttpResponseMessage(HttpStatusCode.NotFound)
        }));
        using var client = new CommunityClient(new Uri("https://community.invalid"), handler);
        var directory = await client.ReadAsync("synthetic-bearer", new("mine", "", null, null), "account-a", default);
        var query = JsonSerializer.SerializeToElement(new
        {
            schemaVersion = 1, targetRef = directory.Items[0].TargetRef, type = "All", query = "", offset = 0
        });
        var filled = BridgePayload.From(await client.ReadLogsAsync("synthetic-bearer", query, "account-a", default));
        page = Page(Row("unknown-time-log", null));
        var empty = BridgePayload.From(await client.ReadLogsAsync("synthetic-bearer", query, "account-a", default));
        Compare(mismatches, "community-logs", empty, filled);
    }

    // Fixed, valid samples for values that differ per run. Each distinct value
    // of an id key gets its own sample, so uniqueness checks still hold.
    private static readonly Dictionary<string, Func<int, string>> Samples = new(StringComparer.Ordinal)
    {
        ["choiceKey"] = Hex, ["resetId"] = Hex, ["scanId"] = Hex, ["previewId"] = Hex, ["nonce"] = Hex,
        ["ticket"] = Hex, ["targetRef"] = Hex, ["logRef"] = Hex,
        ["importedAt"] = Time, ["completedAt"] = Time,
        ["source"] = _ => @"C:\StarBridge\source", ["destination"] = _ => @"D:\StarBridge\data",
        ["revision"] = _ => new string('A', 64),
    };
    private static string Hex(int index) => (index + 1).ToString("x32");
    private static string Time(int index) => $"2026-01-0{index + 1}T00:00:00+00:00";

    private static string Normalize(JsonElement payload)
    {
        var root = JsonNode.Parse(payload.GetRawText())!;
        var seen = new Dictionary<(string Key, string Raw), string>();
        void Visit(JsonNode? node)
        {
            switch (node)
            {
                case JsonObject value:
                    foreach (var (key, child) in value.ToArray())
                    {
                        if (Samples.TryGetValue(key, out var sample) && child is JsonValue text &&
                            text.TryGetValue<string>(out var raw) && !(key == "revision" && raw == "missing"))
                        {
                            if (!seen.TryGetValue((key, raw), out var replacement))
                                seen[(key, raw)] = replacement = sample(seen.Keys.Count(pair => pair.Key == key));
                            value[key] = replacement;
                        }
                        else Visit(child);
                    }
                    break;
                case JsonArray items:
                    foreach (var item in items) Visit(item);
                    break;
            }
        }
        Visit(root);
        return root.ToJsonString();
    }

    private static void Compare(List<string> mismatches, string name, JsonElement empty, JsonElement filled)
    {
        var actual = new JsonObject
        {
            ["empty"] = JsonNode.Parse(Normalize(empty)), ["filled"] = JsonNode.Parse(Normalize(filled))
        }.ToJsonString();
        var path = Path.Combine([HostTestSource.Root, .. FixtureDirectory, name + ".json"]);
        var expected = File.Exists(path) ? JsonNode.Parse(File.ReadAllText(path))!.ToJsonString() : null;
        if (expected != actual) mismatches.Add($"MISMATCH {name}: {actual}");
    }

    private static async Task<JsonElement> Send(IBridgeRequestDispatcher dispatcher, string name, object? payload = null) =>
        Ok(await dispatcher.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 1,
            payload ?? new { schemaVersion = 1 })));

    private static JsonElement Ok(BridgeDispatchBatch batch)
    {
        if (batch.Response.Status != BridgeResponseStatuses.Ok)
            throw new InvalidOperationException(batch.Response.Name + " failed: " + batch.Response.Error?.Code);
        return batch.Response.Payload;
    }

    private static string Line(DateTimeOffset at, string text) => $"<{at:yyyy-MM-dd'T'HH:mm:ss'Z'}> {text}\n";

    private static void Backup(LocalGameplayTimeTests.Fixture f, string name, DateTimeOffset start, double minutes)
    {
        var directory = Path.Combine(Path.GetDirectoryName(f.Log)!, "logbackups");
        Directory.CreateDirectory(directory);
        File.WriteAllText(Path.Combine(directory, name),
            Line(start, "boot") + Line(start.AddSeconds(1), "nickname=\"Pilot-Example\" playerGEID=100") +
            Line(start.AddMinutes(minutes), "<SystemQuit> CSystem::Quit"));
    }

    private static async Task<JsonElement> Scan(IBridgeRequestDispatcher d)
    {
        var body = await Send(d, LocalStatisticsChoiceBridgeDispatcher.HistoryScanStartRequest);
        for (var attempt = 0; body.GetProperty("state").GetString() == "scanning" && attempt < 500; attempt++)
        {
            await Task.Delay(20);
            body = await Send(d, LocalStatisticsChoiceBridgeDispatcher.HistoryScanReadRequest,
                new { schemaVersion = 1, scanId = body.GetProperty("scanId").GetString() });
        }
        return body;
    }

    private static HttpResponseMessage Json(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };

    private sealed class Handler(Func<HttpRequestMessage, Task<HttpResponseMessage>> read) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => read(request);
    }
}
