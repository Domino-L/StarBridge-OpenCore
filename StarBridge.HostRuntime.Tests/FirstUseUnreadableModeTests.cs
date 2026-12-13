using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static partial class FirstUseUnreadableModeTests
{
    private static string Id() => Guid.NewGuid().ToString("N");
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }

    internal static async Task ClockCorrectedDuringStartup()
    {
        using var f = new Fixture();
        var original = new FirstUseModeStore(f.Root).Save(0, Id(), "localPending", () => true);
        var directory = Path.GetDirectoryName(f.State)!;
        var before = Directory.GetFiles(directory).ToDictionary(path => Path.GetFileName(path)!, File.ReadAllBytes);
        var clock = new CorrectedStartupClock(original.SavedAt!.Value);
        using var runtime = await f.Bootstrap(clock);
        await SignedOut(f, runtime);
        Check(f.LastSignedOutConstruction, "Future clock must select the signed-out factory");
        Check(Directory.GetFiles(directory).Length == before.Count && before.All(entry =>
            entry.Value.SequenceEqual(File.ReadAllBytes(Path.Combine(directory, entry.Key!)))),
            "Startup must preserve every mode directory entry and its bytes");
        Check(Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*").Length == 0,
            "Clock correction must not quarantine evidence");
        Check(new FirstUseModeStore(f.Root, clock).Read() == original,
            "A new startup re-evaluates the corrected clock normally");
        f.Local.RequireLocalStateUnchanged();
    }

    private sealed class CorrectedStartupClock(DateTimeOffset savedAt) : TimeProvider
    {
        private int _reads;
        public override DateTimeOffset GetUtcNow() =>
            Interlocked.Increment(ref _reads) == 1 ? savedAt.AddMinutes(-1) : savedAt.AddMinutes(1);
    }

    internal static async Task ClockStartupReplacement()
    {
        using var f = new Fixture();
        var original = new FirstUseModeStore(f.Root).Save(0, Id(), "localPending", () => true);
        f.BeforeBuild = () =>
        {
            var entropy = Encoding.UTF8.GetBytes("StarBridge.first-use-mode.v1");
            var bytes = File.ReadAllBytes(f.State);
            var clear = ProtectedData.Unprotect(bytes, entropy, DataProtectionScope.CurrentUser);
            try
            {
                var replacement = ProtectedData.Protect(clear, entropy, DataProtectionScope.CurrentUser);
                Check(!bytes.SequenceEqual(replacement), "Control replacement retains choice but changes protected bytes");
                File.WriteAllBytes(f.State, replacement);
            }
            finally { CryptographicOperations.ZeroMemory(clear); }
        };
        try
        {
            using var unexpected = await f.Bootstrap(new FirstUseOnlineReturnTests.FrozenSessionTime
                { Now = original.SavedAt!.Value.AddMinutes(-1) });
        }
        catch (LocalFirstUseException error) when (error.Code == "firstUse.context_changed") { return; }
        throw new InvalidOperationException("A replaced record must not inherit the frozen clock decision");
    }

    internal static async Task FutureClock()
    {
        using var f = new Fixture();
        var original = new FirstUseModeStore(f.Root).Save(0, Id(), "localPending", () => true);
        var bytes = File.ReadAllBytes(f.State);
        var clock = new FirstUseOnlineReturnTests.FrozenSessionTime { Now = DateTimeOffset.UtcNow.AddDays(-1) };
        using var runtime = await f.Bootstrap(clock);
        Check(File.Exists(f.State) && bytes.SequenceEqual(File.ReadAllBytes(f.State)) &&
            Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*").Length == 0,
            "Clock-only invalidity must preserve the original mode directory without quarantine");
        await SignedOut(f, runtime);
        clock.Now = DateTimeOffset.UtcNow.AddMinutes(1);
        var restored = new FirstUseModeStore(f.Root, clock);
        Check(restored.Read() == original && !restored.HasUnreadableHistory,
            "Once the clock catches up, the original intent must be readable without durable recovery history");
    }

    internal static async Task Run()
    {
        foreach (var kind in new[] { "garbage", "entropy", "size", "json", "schema", "validation" })
        {
            await RecoversSignedOut(kind);
            Console.WriteLine("PASS unreadable mode: " + kind);
        }
        await LockedState();
        Console.WriteLine("PASS unreadable mode: sharing violation blocks account startup but admits public traffic");
        await MoveCollision();
        Console.WriteLine("PASS unreadable mode: failed quarantine blocks account startup but admits public traffic");
        await RecoveredWriteFailure();
        Console.WriteLine("PASS unreadable mode: failed recovered write still publishes login");
        foreach (var temporary in new[] { false, true })
        {
            await InterruptedRecoveredWrite(temporary);
            Console.WriteLine("PASS unreadable mode: interrupted recovery temporary=" + temporary);
            await LeftoversStayLocked(history: false, temporary ? Id() + ".tmp" : null);
            Console.WriteLine("PASS unreadable mode: leftovers without history block account startup but admit public traffic temporary=" + temporary);
        }
        foreach (var unexpected in new[] { "foreign.tmp", new string('g', 32) + ".tmp", new string('A', 32) + ".tmp", "directory" })
        {
            await LeftoversStayLocked(history: true, unexpected);
            Console.WriteLine("PASS unreadable mode: unexpected recovery content blocks account startup but admits public traffic");
        }
    }

    internal static async Task RecoveredHistoryConsumed()
    {
        using var f = new Fixture();
        await Quarantine(f);
        var archive = Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*").Single();
        var original = File.ReadAllBytes(Path.Combine(archive, "state.bin"));
        using (var runtime = await f.Bootstrap())
        {
            await ManualLogin(f, runtime);
            Check(new FirstUseModeStore(f.Root).Read().Phase == "online", "Recovery must write fresh online mode");
        }
        Check(File.Exists(Path.Combine(f.Root, "first-use-mode-present.v1.bin")), "Prior-use presence must exist");
        Directory.Delete(Path.GetDirectoryName(f.State)!, recursive: true);
        var constructions = f.Constructions;
        using var cold = await f.Bootstrap();
        using var publicWork = cold.PublicNetwork.Enter();
        Check(f.Constructions == constructions && cold.FirstUseMode!.Current.State == "unavailable" &&
            publicWork is not null,
            "Consumed quarantine history keeps account startup blocked but admits public traffic after the mode tree is lost");
        Check(original.SequenceEqual(File.ReadAllBytes(Path.Combine(archive, "state.bin"))),
            "Consuming recovery must preserve the archived unreadable bytes");
    }

    internal static Task QuarantineLockedReread()
    {
        using var f = new Fixture();
        var writer = new FirstUseModeStore(f.Root);
        var original = writer.Save(0, Id(), "localPending", () => true);
        var validBytes = File.ReadAllBytes(f.State);
        File.WriteAllBytes(f.State, Content("garbage"));
        var store = new FirstUseModeStore(f.Root);
        try { store.Read(); throw new InvalidOperationException("Expected unreadable initial observation"); }
        catch (LocalFirstUseException failure) when (failure.UnreadableModeReason == "decrypt") { }
        FirstUseModeChoice? repaired = null;
        var lockedReads = 0;
        store.BeforeQuarantineLock = () =>
        {
            // Deterministically repair between the initial observation and
            // quarantine's lock acquisition, then commit through the real writer.
            File.WriteAllBytes(f.State, validBytes);
            repaired = writer.Save(original.Revision, Id(), "localPending", () => true);
        };
        store.QuarantineReadLocked = () =>
        {
            lockedReads++;
            try
            {
                using var lease = new FileStream(f.State + ".lock", FileMode.Open, FileAccess.ReadWrite, FileShare.None);
                throw new InvalidOperationException("Quarantine re-read must hold the writer's state lease");
            }
            catch (IOException) { }
            try
            {
                writer.Save(repaired!.Revision, Id(), "localPending", () => true);
                throw new InvalidOperationException("The outer lease must exclude the real writer");
            }
            catch (LocalFirstUseException failure) when (failure.Code == "firstUse.mode_write_failed") { }
        };
        Check(!store.QuarantineUnreadable("decrypt") && lockedReads == 1,
            "A valid lock-protected re-read must skip quarantine");
        Check(new FirstUseModeStore(f.Root).Read() == repaired &&
            Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*").Length == 0,
            "Concurrent writer's repaired state and original directory must survive");
        return Task.CompletedTask;
    }

    private static byte[] Content(string kind)
    {
        if (kind == "garbage") return [1, 2, 3];
        if (kind == "size") return [];
        var clear = kind == "json" ? Encoding.UTF8.GetBytes("not JSON") :
            JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = kind == "schema" ? 2 : 1, value = new {
                revision = kind == "validation" ? -1 : 4, operationId = Id(),
                savedAt = DateTimeOffset.UtcNow.AddMinutes(-1), phase = "online" } });
        try
        {
            return ProtectedData.Protect(clear,
                Encoding.UTF8.GetBytes(kind == "entropy" ? "synthetic-wrong-entropy" : "StarBridge.first-use-mode.v1"),
                DataProtectionScope.CurrentUser);
        }
        finally { CryptographicOperations.ZeroMemory(clear); }
    }

    private static async Task RecoversSignedOut(string kind)
    {
        using var f = new Fixture();
        // Seed real prior-mode presence evidence too: quarantine must not be
        // defeated by the marker outside the directory that was moved.
        new FirstUseModeStore(f.Root).Save(0, Id(), "localPending", () => true);
        var bytes = Content(kind);
        File.WriteAllBytes(f.State, bytes);
        File.WriteAllText(Path.Combine(Path.GetDirectoryName(f.State)!, "synthetic-sidecar"), "preserve whole tree");
        var lines = new List<(string Stage, string Reason)>();
        using var capture = IdentityGateJournal.Capture((stage, reason) => lines.Add((stage, reason)));
        using (var runtime = await f.Bootstrap())
        {
            await SignedOut(f, runtime);
            Check(new FirstUseModeStore(f.Root).Read() == FirstUseModeChoice.Unchosen, "Recovered store must read unchosen");
        }
        var quarantines = Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*");
        Check(quarantines.Length == 1 && bytes.SequenceEqual(File.ReadAllBytes(Path.Combine(quarantines[0], "state.bin"))),
            "Original bytes must survive in exactly one quarantine");
        Check(File.ReadAllText(Path.Combine(quarantines[0], "synthetic-sidecar")) == "preserve whole tree",
            "Move the whole original directory");
        var expected = kind is "garbage" or "entropy" ? "decrypt" : kind == "schema" ? "schema" : "format";
        Check(lines.Where(line => line.Stage == "first-use-mode-unreadable").SequenceEqual(new[] { ("first-use-mode-unreadable", expected) }),
            "Exactly one fixed diagnostic stage and reason class; no contents or exception text");

        // Restart before logging in must still suppress the old vault. This also
        // proves that normal store initialization works beyond the bootstrap instance.
        using var cold = await f.Bootstrap();
        await SignedOut(f, cold);
        Check(lines.Count(line => line.Stage == "first-use-mode-unreadable") == 1, "Restart must not log the old quarantine again");
        var login = await cold.DispatchAsync(Request(cold, "account.login")).AsTask().WaitAsync(FirstUseTestWait.Bound);
        if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
        Check(login.Response.Status == BridgeResponseStatuses.Ok && f.Host!.CurrentContext is not null,
            "Manual fake SCM login must succeed, not Blocked");
        var saved = new FirstUseModeStore(f.Root).Read();
        Check(File.Exists(f.State) && saved is { Phase: "online", Revision: 1, OperationId: not null, SavedAt: not null },
            "Manual success must persist a new normal online mode revision and operation");
        Check(f.Transport.TokenRequests == 1 && f.Transport.LastGrant!.Contains("grant_type=authorization_code", StringComparison.Ordinal),
            "Only explicit manual authorization exchanges a token");
        Check(bytes.SequenceEqual(File.ReadAllBytes(Path.Combine(quarantines[0], "state.bin"))), "Login preserves quarantine");
        Check(new FirstUseModeStore(f.Root).ReadForInitialization().Phase == "online", "Next startup reads normal online intent");
        cold.Dispose();
        using var afterLogin = await f.Bootstrap();
        Check(!f.LastSignedOutConstruction, "Readable online intent must select the normal account startup factory");
        f.Local.RequireLocalStateUnchanged();
    }

    private static async Task SignedOut(Fixture f, AccountBridgeRuntime runtime,
        (int Requests, int Points, int Tokens, int Reads)? before = null)
    {
        var expected = before ?? (0, 0, 0, 0);
        var current = await runtime.DispatchAsync(Request(runtime, "account.getCurrent"));
        Check(current.Response.Status == BridgeResponseStatuses.Ok && current.Response.Payload.GetProperty("state").GetString() == "signedOut" &&
            current.Response.AccountContext is null && (!current.Response.Payload.TryGetProperty("displayName", out var name) || name.ValueKind == JsonValueKind.Null),
            "Unreadable mode must expose a signed-out account without retained identity");
        Check(f.Host!.CurrentContext is null && f.Host.HangarIdentity is null && f.Host.GameplayTimeContext is null,
            "No account owner or retained identity is installed");
        foreach (var method in new[] { "profile.getSelf", "friends.list" })
            await runtime.DispatchAsync(Request(runtime, method));
        Check(f.Activity == expected,
            "Before login no vault restore, account request, sharing or presence may leave the host");
        using var admission = runtime.PublicNetwork.Enter();
        Check(admission?.IsCurrent == true, "Public signed-out admission must be open without a setup-completion receipt");
    }

    private static async Task Quarantine(Fixture f)
    {
        new FirstUseModeStore(f.Root).Save(0, Id(), "localPending", () => true);
        File.WriteAllBytes(f.State, Content("garbage"));
        using var runtime = await f.Bootstrap();
        await SignedOut(f, runtime);
        Check(new FirstUseModeStore(f.Root).HasUnreadableHistory, "Quarantine history must be durable");
    }

    private static async Task ManualLogin(Fixture f, AccountBridgeRuntime runtime)
    {
        var login = await runtime.DispatchAsync(Request(runtime, "account.login")).AsTask().WaitAsync(FirstUseTestWait.Bound);
        if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
        Check(login.Response.Status == BridgeResponseStatuses.Ok && login.Response.AccountContext is not null &&
            f.Host!.CurrentContext is not null && f.Vault.Saves > 0,
            "Manual login must save the credential and publish the session even if the mode write fails");
        var current = await runtime.DispatchAsync(Request(runtime, "account.getCurrent"));
        Check(current.Response.Status == BridgeResponseStatuses.Ok && current.Response.AccountContext is not null,
            "Published session must be observable through the bridge");
    }

    private static async Task RecoveredWriteFailure()
    {
        using var f = new Fixture();
        await Quarantine(f);
        var lines = new List<(string Stage, string Reason)>();
        using var capture = IdentityGateJournal.Capture((stage, reason) => lines.Add((stage, reason)));
        using (var runtime = await f.Bootstrap())
        {
            await SignedOut(f, runtime);
            Directory.CreateDirectory(Path.GetDirectoryName(f.State)!);
            // A real store IO failure, after OAuth saves the vault but before
            // the mode commit. No ACL changes or production endpoints needed.
            using (var lease = new FileStream(f.State + ".lock", FileMode.Create, FileAccess.ReadWrite, FileShare.None))
                await ManualLogin(f, runtime);
            Check(!File.Exists(f.State) && new FirstUseModeStore(f.Root).Read() == FirstUseModeChoice.Unchosen,
                "Failed write must retain unchosen mode rather than invent an online receipt");
            Check(lines.Where(line => line.Stage == "first-use-mode-recovered-write-failed").SequenceEqual(
                new[] { ("first-use-mode-recovered-write-failed", "storage") }),
                "Log exactly one fixed reason class without exception text");
        }
        var before = f.Activity;
        using var cold = await f.Bootstrap();
        await SignedOut(f, cold, before);
        Check(f.LastSignedOutConstruction, "Saved credential must not authorize automatic restore after a failed mode write");
        await ManualLogin(f, cold);
        Check(new FirstUseModeStore(f.Root).Read().Phase == "online", "Explicit retry can commit online mode");
        Check(lines.Count(line => line.Stage == "first-use-mode-recovered-write-failed") == 1,
            "Successful retry must not log another write failure");
        f.Local.RequireLocalStateUnchanged();
    }

    private static async Task InterruptedRecoveredWrite(bool temporary)
    {
        using var f = new Fixture();
        await Quarantine(f);
        Directory.CreateDirectory(Path.GetDirectoryName(f.State)!);
        File.WriteAllBytes(f.State + ".lock", []);
        if (temporary) File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(f.State)!, Id() + ".tmp"), [1, 2, 3]);
        using var cold = await f.Bootstrap();
        await SignedOut(f, cold);
        Check(f.LastSignedOutConstruction, "Interrupted recovery must select signed-out startup");
        await ManualLogin(f, cold);
        Check(new FirstUseModeStore(f.Root).Read() is { Phase: "online", Revision: 1 },
            "Manual login after interrupted recovery must persist online intent");
        f.Local.RequireLocalStateUnchanged();
    }

    private static async Task LeftoversStayLocked(bool history, string? unexpected)
    {
        using var f = new Fixture();
        if (history) await Quarantine(f);
        Directory.CreateDirectory(Path.GetDirectoryName(f.State)!);
        File.WriteAllBytes(f.State + ".lock", []);
        if (unexpected == "directory") Directory.CreateDirectory(Path.Combine(Path.GetDirectoryName(f.State)!, Id() + ".tmp"));
        else if (unexpected is not null) File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(f.State)!, unexpected), []);
        var constructions = f.Constructions;
        using var cold = await f.Bootstrap();
        using var publicWork = cold.PublicNetwork.Enter();
        Check(f.Constructions == constructions && cold.FirstUseMode!.Current.State == "unavailable" && publicWork is not null,
            "Ambiguous leftovers keep account startup blocked while admitting public traffic");
        var login = await cold.DispatchAsync(Request(cold, "account.login"));
        Check(login.Response.Status != BridgeResponseStatuses.Ok && f.Activity == (0, 0, 0, 0),
            "Ambiguous leftovers must stay locked with no credential reads or network");
    }

    private static async Task LockedState()
    {
        using var f = new Fixture();
        Directory.CreateDirectory(Path.GetDirectoryName(f.State)!);
        var bytes = Content("garbage"); File.WriteAllBytes(f.State, bytes);
        using (var locked = new FileStream(f.State, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        using (var runtime = await f.Bootstrap())
        {
            using var publicWork = runtime.PublicNetwork.Enter();
            Check(f.Constructions == 0 && runtime.FirstUseMode!.Current.State == "unavailable" && publicWork is not null,
                "Sharing violations retain the locked account host while admitting public traffic");
            var login = await runtime.DispatchAsync(Request(runtime, "account.login"));
            Check(login.Response.Status != BridgeResponseStatuses.Ok, "Locked state must not allow sign-in");
            Check(Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*").Length == 0, "Locked state must not move");
        }
        Check(bytes.SequenceEqual(File.ReadAllBytes(f.State)), "Sharing violation preserves original state");
    }

    private static async Task MoveCollision()
    {
        using var f = new Fixture();
        Directory.CreateDirectory(Path.GetDirectoryName(f.State)!);
        var bytes = Content("garbage"); File.WriteAllBytes(f.State, bytes);
        var clock = new FirstUseOnlineReturnTests.FrozenSessionTime();
        var destination = Path.Combine(f.Root, "first-use-mode-v1.unreadable-" + clock.Now.UtcDateTime.ToString("yyyyMMddHHmmss"));
        Directory.CreateDirectory(destination);
        var store = new FirstUseModeStore(f.Root, clock);
        Check(!store.QuarantineUnreadable("decrypt"), "An occupied destination cannot be overwritten");
        using var runtime = await f.Bootstrap(clock);
        using var publicWork = runtime.PublicNetwork.Enter();
        Check(f.Constructions == 0 && runtime.FirstUseMode!.Current.State == "unavailable" && publicWork is not null,
            "Failed quarantine retains the blocked account host while admitting public traffic");
        Check(Directory.Exists(destination) && Directory.GetFileSystemEntries(destination).Length == 0,
            "Existing sibling must be preserved without replacement");
        Check(bytes.SequenceEqual(File.ReadAllBytes(f.State)), "Failed move must preserve original bytes");
    }

    private static BridgeEnvelope Request(AccountBridgeRuntime runtime, string method) =>
        BridgeEnvelope.Request(method, Id(), runtime.Generation, new { schemaVersion = 1 });

    private sealed class Vault : ITokenVault
    {
        internal int Reads, Saves;
        internal Action? AfterSave;
        private string _key = "synthetic-scm:old-subject", _value = "synthetic-old-refresh";
        internal void SeedAccount(string key) => _key = key;
        public string? LoadActiveAccountKey() { Reads++; return _key; }
        public string? LoadRefreshToken(string key) { Reads++; return key == _key ? _value : null; }
        public void SaveRefreshToken(string key, string value) { Saves++; _key = key; _value = value; AfterSave?.Invoke(); }
        public void DeleteRefreshToken(string key) => throw new InvalidOperationException("Unexpected vault deletion");
    }

    private sealed class Fixture : IDisposable
    {
        internal readonly LocalAccountStopTests.Fixture Local = new(initialSession: false);
        internal string Root => Local.Root;
        internal string State => Path.Combine(Root, "first-use-mode-v1", "state.bin");
        internal readonly FirstUseOnlineReturnTests.Transport Transport = new();
        internal readonly Vault Vault = new();
        internal ScmAccountBridgeHost? Host;
        internal RelaySessionStore? Relay;
        internal Task? Callback;
        internal int Constructions;
        internal bool LastSignedOutConstruction;
        internal Action? BeforeBuild;
        internal Action? BeforeBrowser;
        internal Action? BeforeRelayRequest;
        internal (int Requests, int Points, int Tokens, int Reads) Activity =>
            (Transport.Requests, Transport.PointsOwnedRequests, Transport.TokenRequests, Vault.Reads);
        private readonly FirstUseOnlineReturnTests.Clock _clock = new() { AllowTimers = true };

        internal Task<AccountBridgeRuntime> Bootstrap(TimeProvider? modeTime = null) => AccountBridgeRuntime.CreateWithFirstUseModeAsync(Root,
            token => Build(false), modeTime: modeTime, createSignedOut: token => Build(true));

        internal Task<AccountBridgeRuntime> Build(bool signedOut)
        {
            BeforeBuild?.Invoke();
            Constructions++;
            LastSignedOutConstruction = signedOut;
            var uri = new Uri("https://synthetic.example.invalid/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(Transport), Vault,
                new("synthetic-scm", uri, uri, uri, "synthetic-client", "synthetic-resource", "openid profile.read offline_access", "/callback"),
                authorizationBrowser: OpenBrowser);
            Host = new(oauth, new ScmProfileCacheStore(Root), "synthetic", () => null,
                suppressAutomaticRestore: signedOut, rsiAvatarDownload: (_, _) => Task.FromResult<byte[]?>(null),
                legacyPasswordLogin: Relay is null ? null : new LegacyPasswordLoginClient(uri,
                    new RelaySessionStore(), new RelayTransport { BeforeRequest = BeforeRelayRequest }, Relay));
            return Task.FromResult(AccountBridgeRuntime.CreateAccountBusinessRuntime(Host, Root, null,
                firstUseCandidate: false, candidateIntent: null, backgroundTime: _clock));
        }

        private void OpenBrowser(Uri authorization)
        {
            BeforeBrowser?.Invoke();
            var query = authorization.Query.TrimStart('?').Split('&').Select(value => value.Split('=', 2))
                .ToDictionary(value => Uri.UnescapeDataString(value[0]), value => Uri.UnescapeDataString(value[1]));
            var uri = new Uri(query["redirect_uri"] + "?code=synthetic-code&state=" + Uri.EscapeDataString(query["state"]));
            Check(uri.IsLoopback, "Synthetic browser can only call loopback");
            Callback = SendCallback(uri);
        }
        private static async Task SendCallback(Uri uri)
        {
            using var client = new HttpClient(new SocketsHttpHandler { UseProxy = false });
            using var response = await client.GetAsync(uri);
            response.EnsureSuccessStatusCode();
        }
        public void Dispose() { Host?.Dispose(); Transport.Dispose(); Local.Dispose(); }
    }
}
