using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

internal static class FlutterServiceNoticeTests
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-12-09T12:00:00Z");
    private static int _passed;

    internal static async Task Verify()
    {
        _passed = 0;
        using var rsa = RSA.Create(2048); // Same in-memory test-key pattern as v3; no key files.
        var keys = new Dictionary<string, string> { ["test-update-key"] = rsa.ToXmlString(false) };
        var notice = new FlutterServiceNotice(1, Stamp(Now),
            [new("0.7.4.1", "2026-12-25T00:00:00Z")], "test-update-key", "");
        notice = notice with { Signature = Sign(notice.BuildPayload()) };
        var parsed = FlutterServiceNotice.Read(JsonSerializer.SerializeToUtf8Bytes(notice, Json));
        parsed.Verify(keys);
        Check(parsed.Notices[0].EndOfServiceAt == "2026-12-25T00:00:00Z", "notice signature and wire roundtrip");
        Reject(() => (notice with { IssuedAt = Stamp(Now.AddSeconds(1)) }).Verify(keys), "tampering");
        Reject(() => (notice with { Signature = Sign(notice.BuildPayload().Replace(
            FlutterServiceNotice.SignatureDomain, FlutterInstallerManifestV3.SignatureDomain)) }).Verify(keys), "wrong signature domain");
        var json = JsonSerializer.Serialize(notice, Json);
        Reject(() => FlutterServiceNotice.Read(Encoding.UTF8.GetBytes(json.Insert(1, "\"unknown\":1,"))), "unknown field");
        Reject(() => FlutterServiceNotice.Read(Encoding.UTF8.GetBytes(json.Insert(1, "\"schemaVersion\":1,"))), "duplicate field");
        Reject(() => FlutterServiceNotice.Read(Encoding.UTF8.GetBytes(json.Replace("\"schemaVersion\":1", "\"schemaVersion\":\"1\""))), "strict numeric type");
        Reject(() => (notice with { Notices = Enumerable.Range(0, 65).Select(n =>
            new FlutterServiceNoticeEntry($"0.7.{n}", "2026-12-25T00:00:00Z")).ToArray() }).Verify(keys), "notice limit");
        var watermark = new AutoUpdatePreferences { NoticeIssuedAt = Now, NoticePayloadSha256 = notice.PayloadSha256() };
        Check(notice.IsFresh(watermark, Now), "same issuedAt and payload accepted");
        Check(!(notice with { IssuedAt = Stamp(Now.AddSeconds(-1)) }).IsFresh(watermark, Now), "notice replay rejected");
        Check(!(notice with { Notices = [] }).IsFresh(watermark, Now), "same issuedAt changed payload rejected");
        Check(!(notice with { IssuedAt = Stamp(Now.AddHours(25)) }).IsFresh(watermark, Now), "future notice rejected");
        using (var http = new HttpClient(new Handler(_ => new(HttpStatusCode.NotFound))))
            Check(await FlutterServiceNotice.FetchAsync(http, [new("jp", "https://update.example.invalid/releases/v3.json")],
                null, keys, _ => true, default) is null, "404 optional notice");

        var root = Directory.CreateTempSubdirectory("starbridge-service-notice-").FullName;
        try
        {
            var store = new AutoUpdateStore(root);
            store.AddBlockedVersion("0.7.4.1");
            byte[] current = Manifest(Now, []);
            byte[]? noticeBytes = JsonSerializer.SerializeToUtf8Bytes(notice, Json);
            var allowed = true;
            var statusRequests = 0;
            var downloadRequests = 0;
            var legacyRequests = 0;
            AutoUpdateScheduler Create(string version = "0.7.4.1+42") => new(root, version, "windows-x64",
                [new("jp", "https://update.example.invalid/releases/v3.json")], keys, new DeviceNetworkAdmission(() => allowed),
                new Handler(request =>
                {
                    statusRequests++;
                    Check(request.RequestUri!.AbsolutePath == "/releases/v3.json" || request.RequestUri.AbsolutePath == "/releases/" + FlutterServiceNotice.FileName, "only manifest and notice requests");
                    var isNotice = request.RequestUri!.AbsolutePath.EndsWith(FlutterServiceNotice.FileName, StringComparison.Ordinal);
                    if (isNotice) Check(request.RequestUri.AbsolutePath == "/releases/" + FlutterServiceNotice.FileName, "same-directory notice path");
                    return isNotice && noticeBytes is null ? new(HttpStatusCode.NotFound) :
                        new(HttpStatusCode.OK) { Content = new ByteArrayContent(isNotice ? noticeBytes! : current) };
                }), new Handler(_ => { downloadRequests++; throw new InvalidOperationException("no download expected"); }),
                _ => new Legacy(() => legacyRequests++), () => null, () => GameNetworkObservation.NotRunning, () => long.MaxValue,
                (_, _, _) => Task.CompletedTask, () => Now, _ => { });

            await using (var scheduler = Create())
            {
                await scheduler.CheckOnceAsync();
                Check(!scheduler.Snapshot.CurrentVersionBlocked, "local failures never stop the current version");
                Check(scheduler.Snapshot.EndOfServiceAt == "2026-12-25T00:00:00Z", "notice projected for installed build version");
                current = Manifest(Now.AddSeconds(1), ["0.7.4.1"]);
                await scheduler.CheckOnceAsync();
                Check(scheduler.Snapshot.CurrentVersionBlocked && store.ReadState().CurrentVersionBlocked, "blocked state persists");
                var events = new List<BridgeEnvelope>();
                using var dispatcher = new FlutterUpdateBridgeDispatcher(null, () => "0.7.4.1", () => 1,
                    null, null, scheduler, (generation, state) => BridgeEnvelope.Event(
                        FlutterUpdateBridgeDispatcher.AutoChangedEventName, generation, 1, state));
                dispatcher.EventReady += events.Add;
                var response = (await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                    FlutterUpdateBridgeDispatcher.AutoStateRequestName, "service-notice", 1, new { schemaVersion = 1 }))).Response;
                Check(response.Payload.GetProperty("currentVersionBlocked").GetBoolean(), "autoState carries blocked conclusion");
                scheduler.SetPreferences(false, null);
                Check(events.Any(e => e.Payload.GetProperty("currentVersionBlocked").GetBoolean()), "autoChanged retains blocked conclusion on preference change");
            }
            await using (var restarted = Create())
            {
                Check(restarted.Snapshot.CurrentVersionBlocked, "restart uses persisted blocked state before network");
                restarted.SetPreferences(true, null);
                current = Manifest(Now, []);
                await restarted.CheckOnceAsync();
                Check(restarted.Snapshot.CurrentVersionBlocked, "replay cannot clear blocked conclusion");
                current = Manifest(Now.AddHours(25), []);
                await restarted.CheckOnceAsync();
                Check(restarted.Snapshot.CurrentVersionBlocked, "future manifest cannot clear blocked conclusion");
                current = Manifest(Now.AddSeconds(2), []);
                await restarted.CheckOnceAsync();
                Check(!restarted.Snapshot.CurrentVersionBlocked && !store.ReadState().CurrentVersionBlocked, "new signed manifest clears blocked conclusion");
                allowed = false;
                Check(restarted.Snapshot.UpdateUnavailableReason == "network-disabled", "device brake reports disabled reason");
                allowed = true;
                noticeBytes = null;
                await restarted.CheckOnceAsync();
                Check(restarted.Snapshot.EndOfServiceAt is null && restarted.Snapshot.State == "paused", "404 does not fail updates or show notice");
                noticeBytes = Encoding.UTF8.GetBytes(json.Replace("2026-12-25", "2026-12-26"));
                await restarted.CheckOnceAsync();
                Check(restarted.Snapshot.EndOfServiceAt is null && restarted.Snapshot.State == "paused", "invalid notice does not fail updates");
            }
            store.UpdateState(state => state with { Enabled = false });
            noticeBytes = JsonSerializer.SerializeToUtf8Bytes(notice, Json);
            await using (var disabled = Create())
            {
                Check(!disabled.Snapshot.Enabled, "restart keeps automatic updates disabled");
                current = Manifest(Now.AddSeconds(3), ["0.7.4.1"], paused: false);
                await disabled.CheckOnceAsync();
                Check(disabled.Snapshot.CurrentVersionBlocked && disabled.Snapshot.EndOfServiceAt is not null &&
                    disabled.Snapshot.State == "disabled", "disabled refreshes blocked conclusion and notice without changing display");
                current = Manifest(Now.AddSeconds(4), [], paused: false);
                await disabled.CheckOnceAsync();
                Check(!disabled.Snapshot.CurrentVersionBlocked && !store.ReadState().CurrentVersionBlocked,
                    "disabled clears blocked conclusion from a newer signed manifest");
                current = Manifest(Now.AddSeconds(3), ["0.7.4.1"], paused: false);
                await disabled.CheckOnceAsync();
                Check(!disabled.Snapshot.CurrentVersionBlocked, "disabled still rejects manifest replay");
                Check(downloadRequests == 0 && store.ReadReady() is null && disabled.Snapshot.State == "disabled",
                    "disabled eligible release never downloads or retains ready");
                var legacyBefore = legacyRequests;
                current = "{}"u8.ToArray();
                await disabled.CheckOnceAsync();
                // D1812: with updates off a newer release is still named, so the older feed is asked once. Nothing is fetched.
                Check(legacyRequests == legacyBefore + 1 && downloadRequests == 0 && disabled.Snapshot.State == "disabled",
                    "disabled invalid v3 asks the older feed for the version only");
                legacyBefore = legacyRequests;
                var before = statusRequests;
                allowed = false;
                await disabled.CheckOnceAsync();
                Check(statusRequests == before && downloadRequests == 0 && legacyRequests == legacyBefore, "disabled device network makes zero requests");
                allowed = true;
            }
            current = Manifest(Now.AddSeconds(5), ["0.7.4.1"]);
            await using (var scheduler = Create()) { await scheduler.CheckOnceAsync(); }
            await using (var upgraded = Create("0.7.4.2"))
                Check(!upgraded.Snapshot.CurrentVersionBlocked, "cached status belongs to its installed version");

            byte[] Manifest(DateTimeOffset issued, string[] blocked, bool paused = true)
            {
                var release = new FlutterUpdateChannelRelease("0.7.4.2", [new("jp", "https://update.example.invalid/setup.exe")],
                    new string('a', 64), 123, "Test release", 100, "0.7.4", paused);
                var value = new FlutterInstallerManifestV3(3, "flutter", "windows-x64", "inno-setup", Stamp(issued),
                    new(release, null), blocked, "test-update-key", "");
                return JsonSerializer.SerializeToUtf8Bytes(value with { Signature = Sign(value.BuildPayload()) },
                    new JsonSerializerOptions(Json) { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull });
            }
        }
        finally { Directory.Delete(root, recursive: true); }
        Console.WriteLine($"SUMMARY SERVICE_NOTICE passed={_passed} failed=0");
        string Sign(string payload) => Convert.ToBase64String(rsa.SignData(Encoding.UTF8.GetBytes(payload),
            HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
    }

    private static string Stamp(DateTimeOffset time) => time.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'");
    private static void Check(bool condition, string name)
    { if (!condition) throw new InvalidOperationException(name); _passed++; Console.WriteLine("PASS " + name); }
    private static void Reject(Action action, string name)
    {
        try { action(); }
        catch (Exception e) when (e is InvalidDataException or JsonException or InvalidOperationException)
        { Check(true, name); return; }
        throw new InvalidOperationException("Accepted " + name);
    }
    private sealed class Handler(Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            Task.FromResult(respond(request));
    }
    private sealed class Legacy(Action onCheck) : IApplicationUpdateSource
    {
        public Task<ApplicationUpdateCheck> CheckForUpdateAsync(CancellationToken cancellation = default)
        { onCheck(); return Task.FromResult(new ApplicationUpdateCheck("up-to-date")); }
        public void Dispose() { }
    }
}
