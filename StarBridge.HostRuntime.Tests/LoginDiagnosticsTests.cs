using System.Text;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class LoginDiagnosticsTests
{
    internal static readonly (string Name, Func<Task> Test)[] Cases =
    [
        ("Login report selects latest sign-in and preceding route", Latest),
        ("Login report drops unknown fields and masks embedded sensitive values", Whitelist),
        ("Login report handles missing and exclusively locked files", Missing),
        ("Login report reads only bounded tail", Large),
        ("Login report falls back to latest rotated file", Rotation),
        ("Login report bounds lines and UTF-8 bytes", Bounds),
        ("Login report names a sign-in stopped by the game identity", IdentityStop),
        ("Login report bridge works without account or first-use setup", SignedOutBridge)
    ];

    internal static async Task<int> Run()
    {
        var failures = 0;
        foreach (var (name, test) in Cases)
        {
            try { await test(); Console.WriteLine("PASS " + name); }
            catch (Exception error) { failures++; Console.WriteLine($"FAIL {name}: {error.GetType().Name}"); }
        }
        Console.WriteLine($"SUMMARY login diagnostics passed={Cases.Length - failures} failed={failures}");
        return failures == 0 ? 0 : 1;
    }

    private static string Line(string id, string detail) =>
        $"[2026-12-11 12:00:00.000 +00:00] correlationId={id} {detail}\n";
    private static void Check(bool condition, string label)
    { if (!condition) throw new InvalidOperationException(label); }

    private sealed class Fixture : IDisposable
    {
        internal readonly string Root = Path.Combine(Path.GetTempPath(), "StarBridge-LoginReport-" + Guid.NewGuid().ToString("N"));
        private readonly IDisposable _root;
        internal string Log => Path.Combine(Root, "scm-auth-diagnostics.log");
        internal Fixture() { Directory.CreateDirectory(Root); _root = HostDataRoot.PushPreparedTestRoot(Root); }
        internal void Write(string text) => File.WriteAllText(Log, text, new UTF8Encoding(false));
        public void Dispose() { _root.Dispose(); Directory.Delete(Root, true); }
    }

    private static Task Latest()
    {
        using var f = new Fixture();
        f.Write(Line("r0", "step=region-routing outcome=completed source=old-route") +
            Line("first", "step=sign-in outcome=started clientId=old-login") +
            Line("last", "step=authorize outcome=failed reason=previous-attempt") +
            Line("r1", "step=region-routing outcome=completed source=latest-route") +
            Line("last", "step=sign-in outcome=started clientId=latest-login") +
            Line("other", "step=refresh outcome=failed reason=unrelated") +
            Line("last", "step=sign-in outcome=completed") +
            Line("account-handoff", "step=handoff-owner outcome=failed reason=owner-unconfirmed") +
            Line("account-switch", "step=online-install outcome=failed stage=stageBusiness kind=timeout result=local"));
        var text = LoginDiagnosticsReport.Read();
        Check(text.Contains("latest-route") && text.Contains("latest-login") && text.Contains("unrelated"), "latest lines");
        Check(text.Contains("correlationId=account-handoff step=handoff-owner outcome=failed reason=owner-unconfirmed"), "handoff failure fields");
        Check(text.Contains("correlationId=account-switch step=online-install outcome=failed stage=stageBusiness kind=timeout result=local"), "install failure fields");
        Check(!text.Contains("old-route") && !text.Contains("old-login") && !text.Contains("previous-attempt"), "previous attempt excluded even with reused correlation");
        Console.WriteLine("FIXTURE_REPORT_BEGIN\n" + text + "FIXTURE_REPORT_END");
        return Task.CompletedTask;
    }

    private static Task Whitelist()
    {
        using var f = new Fixture();
        f.Write(Line("last", "step=sign-in outcome=started accessToken=fixture-access refresh=fixture-refresh " +
            "access_token=fixture-access-underscore refresh_token=fixture-refresh-underscore code=fixture-code state=fixture-state unknown=fixture-unknown " +
            "method=browser stage=stageBusiness kind=timeout result=local manifest=verified oauthError=access_denied " +
            "missingCount=2 capabilityCount=3 trusted=true credentialDeleted=false memorySessionCleared=true " +
            "reason=code=fixture-long-sensitive-value failure=state=fixture-long-sensitive-value " +
            "source=token=fixture-long-sensitive-value token=https://auth.example.invalid/oauth/token " +
            "me=https://api.example.invalid/me clientId=desktop codePresent=true stateValidated=false") +
            Line("last", "step=authorize outcome=failed token=fixture-long-sensitive-value me=https://user:pass@example.invalid/me"));
        var text = LoginDiagnosticsReport.Read();
        foreach (var excluded in new[] { "accessToken", "access_token=", "refresh_token=", "code=", "state=", "unknown=", "fixture-code", "fixture-state", "fixture-unknown", "fixture-access", "refresh=", "fixture-refresh", "fixture-long-sensitive-value", "user:pass" })
            Check(!text.Contains(excluded), "excluded fixture field");
        foreach (var included in new[] { "correlationId=last", "method=browser", "stage=stageBusiness", "kind=timeout", "result=local", "manifest=verified", "oauthError=access_denied", "missingCount=2", "capabilityCount=3", "trusted=true", "credentialDeleted=false", "memorySessionCleared=true" })
            Check(text.Contains(included), "allowed fixture field");
        Check(text.Contains("reason=[omitted]") && text.Contains("failure=[omitted]") && text.Contains("source=[omitted]"), "embedded redaction");
        Check(text.Contains("token=https://auth.example.invalid/oauth/token") && text.Contains("me=https://api.example.invalid/me"), "endpoint projection");
        return Task.CompletedTask;
    }

    private static Task Missing()
    {
        using var f = new Fixture();
        Check(LoginDiagnosticsReport.Read().Contains("没有记录"), "missing log");
        f.Write(Line("last", "step=sign-in outcome=started"));
        using var locked = new FileStream(f.Log, FileMode.Open, FileAccess.Read, FileShare.None);
        Check(LoginDiagnosticsReport.Read().Contains("没有记录"), "exclusively locked log");
        return Task.CompletedTask;
    }

    private static Task Large()
    {
        using var f = new Fixture();
        f.Write(Line("old", "step=sign-in outcome=started reason=outside-tail") + new string('x', LoginDiagnosticsReport.TailBytes + 100) + "\n");
        Check(LoginDiagnosticsReport.Read().Contains("没有记录"), "outside tail is ignored");
        File.AppendAllText(f.Log, Line("new", "step=sign-in outcome=started") + Line("new", "step=token outcome=failed status=503"));
        var text = LoginDiagnosticsReport.Read();
        Check(text.Contains("status=503") && !text.Contains("outside-tail"), "tail sign-in");
        return Task.CompletedTask;
    }

    private static Task Rotation()
    {
        using var f = new Fixture();
        var older = Path.Combine(f.Root, "scm-auth-diagnostics.1.log");
        var latest = Path.Combine(f.Root, "scm-auth-diagnostics.2.log");
        File.WriteAllText(older, Line("old", "step=sign-in outcome=started reason=old-rotation"));
        File.SetLastWriteTimeUtc(older, DateTime.UtcNow.AddHours(-1));
        File.WriteAllText(latest, Line("r", "step=region-routing outcome=completed source=rotated-route") +
            Line("new", "step=sign-in outcome=started reason=latest-rotation"));
        f.Write(Line("new", "step=authorize outcome=failed status=504"));
        var text = LoginDiagnosticsReport.Read();
        Check(text.Contains("latest-rotation") && text.Contains("rotated-route") && text.Contains("status=504") && !text.Contains("old-rotation"), "latest rotated correlation");
        File.Delete(f.Log);
        Check(LoginDiagnosticsReport.Read().Contains("latest-rotation"), "rotation without current file");
        return Task.CompletedTask;
    }

    private static Task Bounds()
    {
        using var f = new Fixture();
        f.Write(Line("route", "step=region-routing outcome=completed") +
            Line("last", "step=sign-in outcome=started") +
            string.Concat(Enumerable.Range(2, 100).Select(number => Line("handoff", $"step=authorize outcome=failed reason=row-{number:D3}"))));
        var text = LoginDiagnosticsReport.Read();
        Check(text.Split('\n').Count(line => line.StartsWith('[')) == 81, "80 sign-in lines plus preceding route");
        Check(text.Contains("reason=row-080") && !text.Contains("reason=row-081") && !text.Contains("reason=row-101"), "first 80 lines only");
        f.Write("[2026-12-11 12:00:00.000 +00:00] step=sign-in outcome=started\n");
        Check(LoginDiagnosticsReport.Read().Contains("step=sign-in outcome=started"), "correlation is optional");
        f.Write(Line("last", "step=sign-in outcome=started") + string.Concat(Enumerable.Repeat(Line("last", "step=authorize reason=" + new string('中', 300)), 40)));
        Check(Encoding.UTF8.GetByteCount(LoginDiagnosticsReport.Read()) <= LoginDiagnosticsReport.ReportBytes, "byte cap");
        return Task.CompletedTask;
    }

    private static Task IdentityStop()
    {
        using var f = new Fixture();
        var start = Line("last", "step=sign-in outcome=started") + Line("last", "step=sign-in outcome=completed");
        foreach (var (reason, text) in new[] { ("verificationRequired", "还没有绑定游戏身份"), ("reverifyRequired", "需要重新验证"),
            ("revoked", "需要重新验证"), ("verificationPending", "等待 SCM 确认"), ("mismatch", "与所选日志不一致") })
        {
            f.Write(start + Line("id", $"step=game-identity outcome=blocked reason={reason}"));
            var report = LoginDiagnosticsReport.Read();
            Check(report.Contains(text) && report.Contains("reason=" + reason), "identity stop " + reason);
        }
        f.Write(start + Line("id", "step=game-identity outcome=blocked reason=verificationRequired") +
            Line("id2", "step=game-identity outcome=completed reason=confirmedForHandoff"));
        Check(!LoginDiagnosticsReport.Read().Contains("登录结果"), "a later success clears the stop");
        f.Write(start + Line("id", "step=game-identity outcome=blocked reason=verificationRequired") + start);
        Check(!LoginDiagnosticsReport.Read().Contains("登录结果"), "an older attempt is not reported");
        return Task.CompletedTask;
    }

    private static async Task SignedOutBridge()
    {
        using var f = new Fixture();
        using var support = new ApplicationSupportBridgeDispatcher(f.Root, null);
        using var dispatcher = new CompositeBridgeDispatcher(new Reject(), new Reject(), new Reject(), support: support);
        var response = (await dispatcher.DispatchAsync(BridgeEnvelope.Request(
            "diagnostics.getLoginReport", "login-report-fixture", 0, new { schemaVersion = 1 }))).Response;
        Check(response.Status == BridgeResponseStatuses.Ok && response.AccountContext is null &&
            response.Payload.GetProperty("text").GetString()!.Contains("没有记录"), "signed-out composite dispatch");
        Check(!Directory.EnumerateFiles(f.Root).Any(), "report does not create first-use or account files");
    }

    private sealed class Reject : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default) =>
            throw new InvalidOperationException("Account/lifecycle dispatcher must not be invoked.");
        public void Dispose() { }
    }
}
