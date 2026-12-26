using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class AccountSessionRestoreTests
{
    internal static Task ScmBlockKeepsCredentials() => ScmBlockKeepsCredentials(readsOnly: false);
    internal static Task ScmReadBlockKeepsCredentials() => ScmBlockKeepsCredentials(readsOnly: true);

    // readsOnly: the token refresh succeeds and only GET /me is redirected.
    private static async Task ScmBlockKeepsCredentials(bool readsOnly)
    {
        var clock = new CredentialClock();
        var gateClock = new CelebrationTestClock();
        var vault = new RaceVault();
        var options = RelayTestOptions.From(CreateEnvironmentSettings());
        var key = options.AuthorityId + ":subject-1";
        vault.SaveRefreshToken(key, "synthetic-refresh");
        var blocked = true;
        var refreshes = 0;
        using var handler = new ScmBlockTests.Script(request =>
            blocked && (!readsOnly || request.Method == HttpMethod.Get) ? ScmBlockTests.Blocked() :
            request.RequestUri == options.TokenEndpoint
                ? JsonResponse(HttpStatusCode.OK, "{\"access_token\":\"synthetic-access\",\"refresh_token\":\"synthetic-rotated-" +
                    ++refreshes + "\",\"expires_in\":3600}")
                : JsonResponse(HttpStatusCode.OK, "{\"subject\":\"subject-1\",\"capabilities\":[\"profile.read\"]}"));
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler, new ScmBlockGate { Clock = gateClock, Jitter = () => 0.5 }), vault, options)
        { SessionClock = clock, RestoreBackoffRandom = () => 0.5 };
        void Advance(double seconds)
        {
            clock.Now = clock.Now.AddSeconds(seconds);
            gateClock.Advance(TimeSpan.FromSeconds(seconds));
        }

        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "development", () => null);
        using var runtime = new AccountBridgeRuntime(host);
        var context = new BridgeAccountContext("development", options.AuthorityId, "subject-1");
        // Ten minutes, polled every three seconds.
        for (var i = 0; i < 200; i++)
        {
            var response = (await ReadCurrent(runtime, "scm-block-" + i)).Response;
            AssertEqual("credentialTemporarilyUnavailable", response.Payload.GetProperty("state").GetString(), "never asks to sign in again");
            try
            {
                await host.ReadFriendsAsync(context, JsonSerializer.SerializeToElement(new { schemaVersion = 1 }), default);
                throw new Exception("Expected a blocked business guard");
            }
            catch (AccountBridgeHostException error)
            {
                AssertEqual(AccountBridgeStableErrors.ScmUnreachable, error.Code, "blocked business guard");
                AssertEqual(true, error.Retryable, "blocked business guard can retry");
            }
            Advance(3);
        }
        AssertEqual(true, handler.Sent.Count is > 1 and <= 16, "bounded restore traffic: " + handler.Sent.Count);
        AssertEqual(0, vault.Deletes, "blocking keeps credentials");
        AssertEqual(readsOnly ? "synthetic-rotated-1" : "synthetic-refresh", vault.LoadRefreshToken(key), "the newest credential is kept");
        AssertEqual(readsOnly ? 1 : 0, refreshes, "an unconfirmed refresh is reused");
        AssertEqual(ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable, oauth.LastSessionRestoreOutcome, "temporary outcome");
        if (readsOnly)
        {
            // Two more hours: only an expiring access token is refreshed again.
            for (var i = 0; i < 240; i++)
            {
                try { await oauth.TryRestoreSessionAsync(default); throw new Exception("Expected a blocked read"); }
                catch (HttpRequestException) { }
                Advance(30);
            }
            AssertEqual(true, refreshes <= 3, "bounded refreshes: " + refreshes);
            AssertEqual("synthetic-rotated-" + refreshes, vault.LoadRefreshToken(key), "the newest credential is still kept");
            AssertEqual(0, vault.Deletes, "a long block keeps credentials");
        }
        blocked = false;
        // Both waits are capped at one minute.
        Advance(61);
        AssertEqual("subject-1", (await oauth.TryRestoreSessionAsync(default))?.Subject, "recovers without a new sign-in");
        AssertEqual(true, refreshes <= 3, "recovery reuses the kept refresh: " + refreshes);
    }

    // Held-back attempts sent nothing, so they must not lengthen the wait beyond the brake.
    internal static async Task HeldRestoreFollowsBrake()
    {
        var clock = new CredentialClock();
        var gateClock = new CelebrationTestClock();
        var vault = new RaceVault();
        var options = RelayTestOptions.From(CreateEnvironmentSettings());
        vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "synthetic-refresh");
        var blocked = true;
        using var handler = new ScmBlockTests.Script(request => blocked ? ScmBlockTests.Blocked() :
            request.RequestUri == options.TokenEndpoint
                ? JsonResponse(HttpStatusCode.OK, "{\"access_token\":\"synthetic-access\",\"refresh_token\":\"synthetic-rotated\",\"expires_in\":3600}")
                : JsonResponse(HttpStatusCode.OK, "{\"subject\":\"subject-1\",\"capabilities\":[\"profile.read\"]}"));
        var http = new ScmHttpClient(handler, new ScmBlockGate { Clock = gateClock, Jitter = () => 0.5 });
        var oauth = new OAuthPkceClient(http, vault, options) { SessionClock = clock, RestoreBackoffRandom = () => 0.5 };
        void Advance(double seconds)
        {
            clock.Now = clock.Now.AddSeconds(seconds);
            gateClock.Advance(TimeSpan.FromSeconds(seconds));
        }
        // Another writer drives the brake to its longest step.
        foreach (var wait in new[] { 15, 30, 60, 0 })
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, options.TokenEndpoint);
            try { await http.SendAsync(request); throw new Exception("Expected a blocked write"); }
            catch (ScmUpstreamBlockedException) { }
            Advance(wait);
        }
        for (var i = 0; i < 20; i++)
        {
            try { await oauth.TryRestoreSessionAsync(default); throw new Exception("Expected a held-back restore"); }
            catch (HttpRequestException) { }
            Advance(3);
        }
        AssertEqual(4, handler.Sent.Count, "nothing is sent while cooling");
        blocked = false;
        AssertEqual("subject-1", (await oauth.TryRestoreSessionAsync(default))?.Subject, "recovers as soon as the brake opens");
    }

    internal static async Task BackoffWindowLogsOnce()
    {
        using var f = new BackoffFixture();
        var log = Path.Combine(HostDataRoot.CurrentRoot, "scm-auth-diagnostics.log");
        string[] Lines() => File.ReadLines(log).Where(line =>
            line.Contains("step=session-restore ", StringComparison.Ordinal) ||
            line.Contains("step=refresh-token-vault-load ", StringComparison.Ordinal)).ToArray();
        await f.Unavailable();
        await f.Unavailable();
        var before = Lines().Length;
        for (var i = 0; i < 30; i++) await f.Unavailable();
        AssertEqual(before, Lines().Length, "a waiting window stays quiet");
        AssertEqual(1, f.Refreshes, "and sends nothing");
        // Another account still starts at once, with its own log lines.
        f.Vault.SaveRefreshToken(f.Options.AuthorityId + ":subject-2", "synthetic-other");
        await f.Unavailable();
        AssertEqual(2, f.Refreshes, "account change still resets the wait");
        AssertEqual(true, Lines().Skip(before).Any(line => line.Contains("step=session-restore outcome=started", StringComparison.Ordinal)),
            "a real attempt is logged");
    }
}
