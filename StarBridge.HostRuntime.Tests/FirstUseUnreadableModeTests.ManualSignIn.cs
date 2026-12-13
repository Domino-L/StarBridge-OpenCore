using System.Net;
using System.Net.Http.Json;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Support;

internal static partial class FirstUseUnreadableModeTests
{
    internal static Task ManualWriterBusy() => ManualContextFailure(writerBusy: true);
    internal static Task ManualUnexpectedPhase() => ManualContextFailure(writerBusy: false);

    private static async Task ManualContextFailure(bool writerBusy)
    {
        using var f = new Fixture();
        await Quarantine(f);
        var lines = new List<(string Stage, string Reason)>();
        using var capture = IdentityGateJournal.Capture((stage, reason) => lines.Add((stage, reason)));
        using (var runtime = await f.Bootstrap())
        {
            var mode = runtime.FirstUseMode!;
            const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
            // Exercise the real callback on LoginAsync without production hooks.
            var writer = (SemaphoreSlim)typeof(FirstUseModeRuntime).GetField("_writer", flags)!.GetValue(mode)!;
            if (writerBusy) Check(writer.Wait(0), "Fixture must own the mode writer");
            else typeof(FirstUseModeRuntime).GetField("_accepted", flags)!.SetValue(mode,
                new FirstUseModeChoice(1, Id(), DateTimeOffset.UtcNow, "localPending"));
            try
            {
                var session = await f.Host!.LoginAsync(default).WaitAsync(FirstUseTestWait.Bound);
                if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
                Check(session.State == "signedIn" && f.Host.CurrentContext is not null,
                    "Mode callback context failure must not escape LoginAsync or prevent publication");
            }
            finally { if (writerBusy) writer.Release(); }
            Check(lines.Where(line => line.Stage == "first-use-mode-recovered-write-failed").SequenceEqual(
                new[] { ("first-use-mode-recovered-write-failed", "context") }),
                "Context failures must journal one fixed reason");
            Check(new FirstUseModeStore(f.Root).Read() == FirstUseModeChoice.Unchosen,
                "A failed callback must not persist pending mode or consume recovery");
            if (writerBusy)
            {
                Check(writer.Wait(0), "Callback must not release another operation's lease");
                writer.Release();
            }
        }
        var before = f.Activity;
        using var cold = await f.Bootstrap();
        await SignedOut(f, cold, before);
        await ManualLogin(f, cold);
        Check(new FirstUseModeStore(f.Root).Read().Phase == "online", "Cold manual retry must remain available");
        f.Local.RequireLocalStateUnchanged();
    }

    internal static async Task ManualNotificationFailure()
    {
        foreach (var relay in new[] { false, true })
        {
            using var f = new Fixture();
            if (relay) f.Relay = new RelaySessionStore();
            await Quarantine(f);
            var lines = new List<(string Stage, string Reason)>();
            using var capture = IdentityGateJournal.Capture((stage, reason) => lines.Add((stage, reason)));
            using (var runtime = await f.Bootstrap())
            {
                f.Host!.ManualSignInAccepted = () => throw new InvalidOperationException("Synthetic notification failure");
                if (relay)
                {
                    var payload = JsonSerializer.SerializeToElement(new
                        { schemaVersion = 1, email = "synthetic@example.invalid", password = "synthetic" });
                    var result = (LegacyPasswordLoginResult)await f.Host.LoginLegacyAsync(payload, f.Host.Generation, default);
                    Check(result.Outcome == "verified" && (await f.Host.GetCurrentAsync(default)).State == "legacySignedIn",
                        "Legacy notification failure must still publish the verified Relay session");
                }
                else
                {
                    var session = await f.Host.LoginAsync(default).WaitAsync(FirstUseTestWait.Bound);
                    if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
                    Check(session.State == "signedIn", "SCM notification failure must still publish the verified session");
                }
                Check(f.Host.CurrentContext is not null && lines.Contains(("first-use-mode-recovered-write-failed", "notification")),
                    "Both callers must contain callback exceptions and journal only a fixed reason");
            }
            using var cold = await f.Bootstrap();
            await ManualLogin(f, cold);
            Check(new FirstUseModeStore(f.Root).Read().Phase == "online", "Notification failure must not lock the next manual sign-in");
        }
    }

    internal static async Task RelayForgetColdRestore()
    {
        using var f = new Fixture();
        f.Relay = new RelaySessionStore { Value = new("synthetic-relay", "old@example.invalid", "synthetic-relay-token", DateTimeOffset.UtcNow) };
        f.Relay.BeforeDelete = () =>
        {
            Check(new FirstUseModeStore(f.Root).Read().Phase == "online", "Forget failure must occur after online commit");
            throw new IOException("Synthetic Relay delete failure");
        };
        await Quarantine(f);
        var lines = new List<(string Stage, string Reason)>();
        using var capture = IdentityGateJournal.Capture((stage, reason) => lines.Add((stage, reason)));
        var published = false;
        using (var runtime = await f.Bootstrap())
        {
            try
            {
                var session = await f.Host!.LoginAsync(default).WaitAsync(FirstUseTestWait.Bound);
                published = session.State == "signedIn";
            }
            catch (IOException) { /* Base escapes after mode online; still check cold authority below. */ }
            if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
            Check(f.Relay.Deletes == 1 && f.Relay.Value is not null && new FirstUseModeStore(f.Root).Read().Phase == "online",
                "Fixture must retain an old Relay session after a new SCM online commit");
        }
        var relayReads = f.Relay.Reads;
        using (var cold = await f.Bootstrap())
        {
            var session = await f.Host!.GetCurrentAsync(default).WaitAsync(FirstUseTestWait.Bound);
            Check(session.State == "signedIn" && f.Host.CurrentContext?.Authority == "synthetic-scm" && f.Relay.Reads == relayReads,
                "Cold startup must restore the newer SCM authority without loading the leftover Relay session");
        }
        Check(published && lines.Contains(("manual-sign-in-relay-forget-failed", "storage")),
            "Relay cleanup failure must journal a fixed reason and preserve successful LoginAsync publication");
        // A later explicit Relay choice must still win over the previous SCM marker.
        f.Relay.BeforeDelete = null;
        using (var host = await f.Bootstrap())
        {
            // Model a signed-out host while retaining the old SCM vault. Explicit
            // Relay selection, rather than deleting SCM credentials, must win.
            f.Host!.SuppressAutomaticRestoreAtStartup();
            var payload = JsonSerializer.SerializeToElement(new
                { schemaVersion = 1, email = "synthetic@example.invalid", password = "synthetic" });
            var result = (LegacyPasswordLoginResult)await f.Host.LoginLegacyAsync(payload, f.Host.Generation, default);
            Check(result.Outcome == "verified", "A later explicit Relay sign-in remains supported");
        }
        using var later = await f.Bootstrap();
        Check((await f.Host!.GetCurrentAsync(default)).State == "legacySignedIn", "Cold startup follows the later explicit Relay choice");
    }

    private sealed class RelaySessionStore : ILegacyMigrationCredentialStore
    {
        internal LegacyMigrationCredential? Value;
        internal Action? BeforeDelete;
        internal int Deletes, Reads, Saves;
        public LegacyMigrationCredential? Load() { Reads++; return Value; }
        public void Save(LegacyMigrationCredential value) { Saves++; Value = value; }
        public void Delete() { Deletes++; BeforeDelete?.Invoke(); Value = null; }
    }

    private sealed class RelayTransport : HttpMessageHandler
    {
        internal Action? BeforeRequest;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            BeforeRequest?.Invoke();
            Check(request.RequestUri?.Host == "synthetic.example.invalid" &&
                request.RequestUri.AbsolutePath is "/api/auth/login" or "/api/auth/session", "Only injected synthetic Relay requests are allowed");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(new
                { accountId = "synthetic-relay", email = "synthetic@example.invalid", token = "synthetic-relay-token", callsign = "Synthetic Pilot" }) });
        }
    }
}
