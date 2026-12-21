using System.Reflection;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;

internal static partial class LocalLogEvidenceOwnerTests
{
    private static void SessionCacheIncremental() => SessionCacheIncrementalCore(false);

    private static void SessionCacheIncrementalCore(bool current)
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        File.WriteAllText(f.Log, new string('b', 32000) + "\n");
        var baseline = f.Reader.Capture(f.Log, "LIVE");
        FreshGameEvidenceResult Read() => current ? f.Reader.ReadCurrent(f.Log, "LIVE") : f.Reader.Read(f.Log, "LIVE", baseline);
        for (var call = 0; call < 5; call++)
        {
            var added = call == 0 ? new string('x', 32000) + "\n" + GatewayLine(Start) : "ordinary heartbeat\n";
            File.AppendAllText(f.Log, added);
            var before = f.Reader.ParsedBytes;
            var diskBefore = f.Reader.BytesRead;
            Require(Read().State == "candidate" &&
                f.Reader.FullScanCount == 1 && f.Reader.ParsedBytes - before ==
                    (call == 0 ? new FileInfo(f.Log).Length : System.Text.Encoding.UTF8.GetByteCount(added)),
                "Each stable-session read parses exactly its appended complete bytes.");
            if (call > 0) Require(f.Reader.BytesRead - diskBefore <= System.Text.Encoding.UTF8.GetByteCount(added) * 2 + 8192,
                "Cached reads use at most two new-byte passes and two 4 KB anchor checks.");
        }
        var parsed = f.Reader.ParsedBytes;
        Require(Read().State == "candidate" && f.Reader.ParsedBytes == parsed &&
            f.Reader.FullScanCount == 1, "A no-append commit check reuses the same summary without parsing.");
    }

    private static void SessionCacheInjection()
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        var baseline = f.Reader.Capture(f.Log, "LIVE");
        File.AppendAllText(f.Log, GatewayLine(Start));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "First read establishes identity.");
        File.AppendAllText(f.Log, "heartbeat\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "Second read keeps identity.");
        var added = ChatIdentity(Start);
        File.AppendAllText(f.Log, added);
        var before = f.Reader.ParsedBytes;
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "conflict" && f.Reader.FullScanCount == 1 &&
            f.Reader.ParsedBytes - before == System.Text.Encoding.UTF8.GetByteCount(added),
            "Third-read injection conflicts using only appended bytes.");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "conflict" && f.Reader.FullScanCount == 1,
            "The conflict remains sticky without another full scan.");
    }

    private static void SessionCacheReset(string reason)
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        var baseline = f.Reader.Capture(f.Log, "LIVE");
        File.AppendAllText(f.Log, GatewayLine(Start));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate" && f.Reader.FullScanCount == 1,
            "Initial session is scanned once.");
        if (reason == "rotation")
        {
            File.Move(f.Log, f.Log + ".fixture-old");
            File.WriteAllText(f.Log, GatewayLine(Start));
        }
        else if (reason == "restart") f.Running(Start, "fixture-restarted-session");
        else baseline = baseline with { CapturedAt = Start.AddTicks(-1) };
        var before = f.Reader.ParsedBytes;
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate" && f.Reader.FullScanCount == 2 &&
            f.Reader.ParsedBytes - before == new FileInfo(f.Log).Length,
            "Changing any component of the session key requires a complete scan.");
    }

    private static void SessionCacheChanged(bool truncate)
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        var baseline = f.Reader.Capture(f.Log, "LIVE");
        var prefix = new string('x', 32000) + "\n";
        File.AppendAllText(f.Log, prefix + GatewayLine(Start) + "heartbeat\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "Seed a complete summary.");
        File.WriteAllText(f.Log, prefix + GatewayLine(Start) + (truncate ? "" : "HEARTBEAT\n"));
        // A rewritten or shrunk tail drops the cached summary and rebuilds it in the
        // same call with one complete scan; no stale summary is reused.
        var before = f.Reader.ParsedBytes;
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate" && f.Reader.FullScanCount == 2 &&
            f.Reader.ParsedBytes - before == new FileInfo(f.Log).Length,
            "Changed prefix or length rebuilds the summary with one complete scan in the same call.");
    }

    private static void SessionCachePartial()
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        var baseline = f.Reader.Capture(f.Log, "LIVE");
        var complete = System.Text.Encoding.UTF8.GetBytes("\uFEFF" + GatewayLine(Start).Replace("\n", "\r"));
        File.WriteAllBytes(f.Log, [.. complete, (byte)'\n', 0xe4, 0xb8]);
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "incomplete", "Partial UTF-8 is not decoded.");
        using (var append = new FileStream(f.Log, FileMode.Append)) append.Write([0xad, (byte)'\r']);
        var before = f.Reader.ParsedBytes;
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate" && f.Reader.ParsedBytes - before == 4,
            "Only the unfinished UTF-8 line is replayed through its CR boundary.");
        File.AppendAllText(f.Log, "\n" + GatewayLine(Start));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate" && f.Reader.FullScanCount == 1,
            "Split CRLF and initial BOM preserve the reusable raw anchor.");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "The next prefix verification agrees.");
    }

    private static void SessionCacheMarkers()
    {
        foreach (var invalid in new[] { false, true })
        {
            using var f = new Fixture();
            f.Running(Start.AddMinutes(-1));
            var baseline = f.Reader.Capture(f.Log, "LIVE");
            File.AppendAllText(f.Log, GatewayLine(Start));
            Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "Establish a candidate.");
            File.AppendAllText(f.Log, invalid ? InvalidIdentity(Start) :
                "<2026-01-01T12:00:00Z> <SystemQuit> CSystem::Quit\n");
            for (var call = 0; call < 2; call++)
                Require(f.Reader.Read(f.Log, "LIVE", baseline).State == (invalid ? "conflict" : "waiting") &&
                    f.Reader.FullScanCount == 1, "Invalid and quit markers survive no-append reads.");
        }
    }

    private static void SessionCacheReread()
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        var baseline = f.Reader.Capture(f.Log, "LIVE");
        File.AppendAllText(f.Log, GatewayLine(Start));
        var probes = 0;
        var reader = new FreshGameEvidenceReader(() =>
        {
            if (++probes == 2) File.AppendAllText(f.Log, ChatIdentity(Start));
            return f.Process;
        }, f.Clock);
        Require(reader.Read(f.Log, "LIVE", baseline).State == "conflict" && reader.FullScanCount == 1 &&
            reader.ParsedBytes == new FileInfo(f.Log).Length,
            "An append at the final process check is parsed incrementally before acceptance.");
    }

    // Synthetic Chat records retain general parsing but cannot authorize automatic confirmation.
    private static string ChatIdentity(DateTimeOffset at, bool same = false) =>
        Line(at, same ? "Pilot-Example" : "Injected-Pilot", same ? "100" : "999")
            .Replace("> nickname=", "> [Chat] nickname=", StringComparison.Ordinal);

    private static string InvalidIdentity(DateTimeOffset at) =>
        Line(at).Replace(" playerGEID=", " nickname=\"Duplicate-Pilot\" playerGEID=", StringComparison.Ordinal);

    private static void SessionIdentity(string scenario)
    {
        // Exercise both independent confirmation paths against the same scope.
        foreach (var automatic in new[] { false, true })
        {
            using var f = new Fixture();
            var selected = f.Select(); // Empty history establishes the fresh gate.
            var processStart = scenario == "old" ? Start : Start.AddMinutes(-1);
            f.Running(processStart);
            LocalLogEvidenceObservation? preview = null;
            if (scenario is "incremental" or "invalidPrefix")
            {
                File.AppendAllText(f.Log, scenario == "invalidPrefix" ? InvalidIdentity(Start) : GatewayLine(Start));
                var saved = f.Store.Read();
                var previous = saved.Sources.Single().Baseline!;
                var baseline = f.Reader.Capture(f.Log, "LIVE");
                Require(baseline.Cursor == new FileInfo(f.Log).Length && baseline.Cursor > 0 &&
                    baseline.ProcessSessionKey == FreshGameEvidenceReader.SessionKey(f.Process),
                    "The persisted cursor covers an identity in the current time window.");
                f.Store.RequireFreshGameEvidence(saved.Revision, Op(), selected.SourceKey!, baseline, () => true,
                    LocalGameEvidenceValidation.Key(previous));
                f.Owner.Invalidate();
            }
            else if (scenario != "sole")
            {
                File.AppendAllText(f.Log, scenario == "invalidFirst" ? InvalidIdentity(Start) : GatewayLine(Start));
                if (scenario != "invalidFirst") preview = f.Refresh();
            }

            var injected = scenario switch
            {
                "same" or "invalidPrefix" => ChatIdentity(Start, same: true),
                "case" => GatewayLine(Start, "PILOT-EXAMPLE", "000100"),
                "idOnly" => GatewayLine(Start, id: "999"),
                "invalidFirst" => GatewayLine(Start),
                "invalidAfter" => InvalidIdentity(Start),
                "control" => GatewayLine(Start).Replace(" playerGEID=", "\u0001 playerGEID=", StringComparison.Ordinal),
                "old" => ChatIdentity(Start.AddSeconds(-1)),
                _ => ChatIdentity(Start)
            };
            File.AppendAllText(f.Log, injected);
            var before = File.ReadAllBytes(f.StatePath);
            var accepted = scenario is "same" or "case" or "old" or "sole";
            var baselineNow = f.Store.Read().Sources.Single().Baseline!;
            Require(f.Reader.Read(f.Log, "LIVE", baselineNow).State == (accepted ? "candidate" : "conflict"),
                "Fresh evidence must compare every in-window identity, including the prefix.");
            Require(f.Reader.ReadCurrent(f.Log, "LIVE").State == (accepted ? "candidate" : "conflict"),
                "Current-session evidence must enforce the same identity constraint.");
            if (automatic)
            {
                var result = f.Owner.TryAutoConfirm(selected.SourceKey!);
                Require(result.Confirmed == (accepted && scenario != "sole"), "Automatic confirmation requires trusted provenance as well as consistent identity.");
                if (scenario == "sole") Require(result.BlockedReason == "confirmRequired", "Chat-only evidence requests manual confirmation.");
            }
            else if (accepted)
            {
                var candidate = f.Refresh();
                f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!);
            }
            else
            {
                // Revalidate a previously issued key where possible, before any
                // Refresh can clear cached authority. Otherwise no key may confirm.
                try
                {
                    f.Owner.Confirm(selected.SourceKey!, preview?.EvidenceKey ?? Op());
                    throw new InvalidOperationException("Conflicting session identity was confirmed.");
                }
                catch (LocalFirstUseException error) when (error.Code is "firstUse.evidence_required" or "firstUse.context_changed") { }
            }
            if (accepted && !(automatic && scenario == "sole"))
                Require(f.Store.Read().Profiles.Count == 1 && f.Refresh().IdentityConfirmed,
                    "Consistent evidence can still confirm and activate one local profile.");
            else if (automatic && scenario == "sole")
                Require(f.Store.Read().Profiles.Count == 0 && before.SequenceEqual(File.ReadAllBytes(f.StatePath)),
                    "Untrusted-only evidence never writes automatic identity state.");
            else
                Require(f.Refresh().State == "conflict" && f.Store.Read().Profiles.Count == 0 &&
                    before.SequenceEqual(File.ReadAllBytes(f.StatePath)),
                    "Rejected manual and automatic attempts preserve the stored bytes.");
        }
    }

    private static async Task SessionInjectionConfirmHandle(bool incremental, bool rewrite = false)
    {
        using var f = new Fixture();
        var selected = f.Select();
        f.Running(Start.AddMinutes(-1));
        File.AppendAllText(f.Log, GatewayLine(Start));
        if (incremental)
        {
            var saved = f.Store.Read();
            var previous = saved.Sources.Single().Baseline!;
            var baseline = f.Reader.Capture(f.Log, "LIVE");
            f.Store.RequireFreshGameEvidence(saved.Revision, Op(), selected.SourceKey!, baseline, () => true,
                LocalGameEvidenceValidation.Key(previous));
            // Issue a real preview from a complete post-cursor line, retaining
            // the first identity before the cursor for commit-time comparison.
            File.AppendAllText(f.Log, GatewayLine(Start));
        }
        var candidate = f.Refresh();
        if (rewrite)
        {
            File.AppendAllText(f.Log, new string('x', 9000) + "\n");
            candidate = f.Refresh();
        }
        Require(candidate is { State: "candidate", Origin: "freshSession", EvidenceKey: not null },
            "Manual confirmation starts from an issued current-session preview.");
        var ownerReader = (FreshGameEvidenceReader)typeof(LocalLogEvidenceOwner)
            .GetField("_fresh", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(f.Owner)!;
        var scansBeforeCommit = ownerReader.FullScanCount;
        var device = Path.Combine(f.Root, "device");
        var modes = new FirstUseModeStore(device);
        var pending = modes.Save(0, Op(), "localPending", () => true);
        modes.Save(pending.Revision, Op(), "local", () => true);
        using var runtime = await AccountBridgeRuntime.CreateWithFirstUseModeAsync(device,
            _ => throw new InvalidOperationException("Local evidence test cannot construct an online owner."),
            localGameProbe: () => f.Process);
        using var settings = new LocalDeviceSetupReaderTests.Fixture();
        runtime.ConfigureFirstUseDeviceSetup(settings.Application, settings.Overlay, settings.Notifications, settings.Reminder);
        await using var native = new NativeAccountRuntimeBinding(runtime);
        using var guide = new FirstUseBridgeDispatcher(device, runtime, native,
            new FirstUseStartupReader(device, () => new("fresh", "0.7.4.2")), new NoPicker(),
            _ => throw new InvalidOperationException("Local evidence test cannot configure an account."), () => "en");
        const BindingFlags hidden = BindingFlags.Instance | BindingFlags.NonPublic;
        typeof(FirstUseBridgeDispatcher).GetField("_evidence", hidden)!.SetValue(guide, f.Owner);
        var capture = (Task)typeof(FirstUseBridgeDispatcher).GetMethod("Capture", hidden)!.Invoke(guide, [CancellationToken.None])!;
        await capture;
        var view = capture.GetType().GetProperty("Result")!.GetValue(capture)!;
        var checkpoint = new Dictionary<string, object?> {
            ["step"] = "identity", ["mode"] = "local", ["sourceKey"] = candidate.SourceKey,
            ["evidenceKey"] = candidate.EvidenceKey
        };
        var before = File.ReadAllBytes(f.StatePath);
        if (rewrite)
        {
            var original = GatewayLine(Start);
            RewriteSyntheticLine(f, original);
        }
        else File.AppendAllText(f.Log, ChatIdentity(Start));
        // Match the existing confirmHandle action tests: invoke the actual
        // dispatcher action with a captured view, isolating its commit guard.
        var action = (Task<bool?>)typeof(FirstUseBridgeDispatcher).GetMethod("Execute", hidden)!
            .Invoke(guide, ["confirmHandle", checkpoint, view, CancellationToken.None, null])!;
        try { await action; throw new InvalidOperationException("confirmHandle accepted conflicting session evidence."); }
        catch (LocalFirstUseException error) when (error.Code is "firstUse.evidence_required" or "firstUse.evidence_changed" or "firstUse.context_changed") { }
        Require(f.Store.Read().Profiles.Count == 0 && before.SequenceEqual(File.ReadAllBytes(f.StatePath)),
            "The actual confirmHandle action rejects injected evidence without writing local state.");
        Require(ownerReader.FullScanCount == scansBeforeCommit,
            "The confirmHandle commit guard reuses the owner's existing session summary.");
    }
}
