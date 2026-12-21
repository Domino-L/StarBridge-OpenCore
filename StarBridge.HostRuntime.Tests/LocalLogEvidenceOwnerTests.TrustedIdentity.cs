using System.Reflection;
using StarBridge.HostRuntime.Onboarding;

internal static partial class LocalLogEvidenceOwnerTests
{
    private static string GatewayLine(DateTimeOffset at, string handle = "Pilot-Example", string id = "100",
        bool precise = true, string eventName = "Expect Incoming Connection") =>
        $"<{at.ToString(precise ? "yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'" : "yyyy-MM-dd'T'HH:mm:ss'Z'")}> [Notice] <{eventName}> " +
        $"session=S node_id=N nickname=\"{handle}\" playerGEID={id} [Team_Network][Network][Gateway]\n";

    private static string LoginLine(DateTimeOffset at, string handle = "Pilot-Example", string id = "100") =>
        $"<{at:yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'}> [Notice] <AccountLoginCharacterStatus_Character> Character: " +
        $"createdAt 0 - updatedAt 0 - geid {id} - accountId 0 - name {handle} - state STATE_CURRENT [Team_GameServices][Login]\n";

    private static FreshGameEvidenceReader OwnerReader(Fixture f) => (FreshGameEvidenceReader)typeof(LocalLogEvidenceOwner)
        .GetField("_fresh", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(f.Owner)!;

    // Generated fixtures only. Never use real Game.log content in these tests.
    private static string[] RecheckLines() => [ChatIdentity(Start, same: true),
        GatewayLine(Start.AddTicks(1)), LoginLine(Start), ChatIdentity(Start.AddTicks(2), same: true)];

    private static void RewriteSyntheticLine(Fixture f, string original)
    {
        var replacement = original.Replace("Pilot-Example", "Pilot-Recheck", StringComparison.Ordinal);
        Require(replacement != original && System.Text.Encoding.UTF8.GetByteCount(original) ==
            System.Text.Encoding.UTF8.GetByteCount(replacement), "Fixture rewrite preserves byte length.");
        var content = File.ReadAllText(f.Log);
        var offset = content.IndexOf(original, StringComparison.Ordinal);
        Require(offset >= 0, "Synthetic evidence line exists.");
        // In-place overwrite preserves file identity, total size and the distant anchor.
        using var file = new FileStream(f.Log, FileMode.Open, FileAccess.Write, FileShare.ReadWrite);
        file.Position = System.Text.Encoding.UTF8.GetByteCount(content.AsSpan(0, offset));
        file.Write(System.Text.Encoding.UTF8.GetBytes(replacement));
    }

    private static void IdentityLineRecheck(string changed, bool duringCommit = false)
    {
        using var f = new Fixture();
        var selected = f.Select();
        f.Clock.Now = Start.AddSeconds(1);
        f.Running(Start.AddMinutes(-1));
        var lines = RecheckLines();
        File.AppendAllText(f.Log, string.Concat(lines) + "ordinary heartbeat\n" + new string('x', 9000) + "\n");
        var preview = f.Refresh();
        Require(preview is { State: "candidate", TrustedGateway: true, LoginConsistent: true },
            "All four independent evidence receipts are established before mutation.");
        var before = File.ReadAllBytes(f.StatePath);
        var scans = OwnerReader(f).FullScanCount;
        void Rewrite()
        {
            if (changed == "unrelated")
            {
                using var file = new FileStream(f.Log, FileMode.Open, FileAccess.Write, FileShare.ReadWrite);
                file.Position = System.Text.Encoding.UTF8.GetByteCount(string.Concat(lines));
                file.WriteByte((byte)'O');
            }
            else RewriteSyntheticLine(f, lines[changed switch { "first" => 0, "gateway" => 1, "login" => 2, _ => 3 }]);
        }
        if (!duringCommit) Rewrite();
        var invoked = false;
        var result = f.Owner.TryAutoConfirm(selected.SourceKey!, confirm: (key, evidence) =>
        {
            invoked = true;
            if (duringCommit) Rewrite();
            f.Owner.Confirm(key, evidence);
        });
        if (changed == "unrelated")
            Require(result.Confirmed && f.Store.Read().Profiles.Count == 1,
                "An equal-length edit outside evidence and anchor does not prevent confirmation.");
        else
        {
            Require(!result.Confirmed && result.BlockedReason == "notFresh" && invoked == duringCommit &&
                before.SequenceEqual(File.ReadAllBytes(f.StatePath)) && f.Store.Read().Profiles.Count == 0,
                "Rewritten evidence rejects confirmation and preserves stored bytes.");
            Require(OwnerReader(f).FullScanCount == scans && f.Owner.Current.State == "checking",
                "Mismatch discards authority without rebuilding a summary during submission.");
        }
    }

    private static void IdentityLineRecheckBytes(bool current, bool crlf = false, bool shared = false)
    {
        using var f = new Fixture();
        f.Clock.Now = Start.AddSeconds(1);
        f.Running(Start.AddMinutes(-1));
        var lines = shared ? new[] { GatewayLine(Start) } : RecheckLines();
        var content = "\uFEFF" + string.Concat(lines);
        if (crlf) content = content.Replace("\n", "\r\n", StringComparison.Ordinal);
        File.WriteAllText(f.Log, content + new string('x', 9000) + "\n");
        var baseline = new LocalGameEvidenceBaseline(Start, null, 0, null,
            FreshGameEvidenceReader.SessionKey(f.Process), f.Process.StartedAt);
        FreshGameEvidenceResult Read(bool verify) => current
            ? f.Reader.ReadCurrent(f.Log, "LIVE", verifyEvidence: verify)
            : f.Reader.Read(f.Log, "LIVE", baseline, verifyEvidence: verify);
        Require(Read(false).State == "candidate", "Seed all receipts.");
        var before = f.Reader.BytesRead;
        Require(Read(false).State == "candidate", "Ordinary cached read succeeds.");
        var ordinaryBytes = f.Reader.BytesRead - before;
        before = f.Reader.BytesRead;
        var parsed = f.Reader.ParsedBytes;
        Require(Read(true).State == "candidate", "Submission rechecks all receipts.");
        var submissionBytes = f.Reader.BytesRead - before;
        // CR and LF each occupy one byte, so the first-terminator receipt length
        // is unchanged for CRLF. The BOM belongs to the first receipt.
        var proofBytes = lines.Sum(line => System.Text.Encoding.UTF8.GetByteCount(line)) + 3;
        Require(ordinaryBytes == 8192 && submissionBytes == proofBytes + 4096 && f.Reader.ParsedBytes == parsed &&
            f.Reader.FullScanCount == 1, "Only the four distinct line ranges are additionally read; parsing stays incremental.");
    }

    private static void TrustedIdentityCases()
    {
        var gateway = GatewayLine(Start);
        var cases = new (string Content, bool Confirmed, string? Reason, string State)[] {
            (LoginLine(Start.AddSeconds(-9)) + gateway, true, null, "candidate"),
            (LoginLine(Start, "PILOT-EXAMPLE", "000100") + gateway, true, null, "candidate"),
            (GatewayLine(Start, eventName: "Channel Created"), true, null, "candidate"),
            (Line(Start).Replace("> nickname", "> [Notice] nickname"), false, "confirmRequired", "candidate"),
            (ChatIdentity(Start), false, "confirmRequired", "candidate"),
            (LoginLine(Start, id: "999") + Line(Start), false, "confirmRequired", "candidate"),
            (LoginLine(Start, "Other-Pilot") + gateway, false, "handleChanged", "candidate"),
            (LoginLine(Start, id: "999") + gateway, false, "handleChanged", "candidate"),
            (gateway.Replace("[Notice]", "[Warning]"), false, "confirmRequired", "candidate"),
            (gateway.Replace("[Gateway]", ""), false, "confirmRequired", "candidate"),
            (gateway.Replace("[Notice] <", "[Notice] extra <"), false, "confirmRequired", "candidate"),
            (GatewayLine(Start, eventName: "Channel Connection Complete"), false, "confirmRequired", "candidate"),
            (gateway + GatewayLine(Start, "Other-Pilot", "999"), false, "notFresh", "conflict"),
            (LoginLine(Start) + LoginLine(Start, id: "999") + gateway, false, "notFresh", "conflict")
        };
        foreach (var test in cases)
        {
            using var f = new Fixture();
            f.Clock.Now = Start.AddSeconds(-10);
            var selected = f.Select();
            f.Clock.Now = Start;
            f.Running(Start.AddMinutes(-1));
            File.AppendAllText(f.Log, test.Content);
            var before = File.ReadAllBytes(f.StatePath);
            Require(f.Owner.TryAutoConfirm(selected.SourceKey!) == (test.Confirmed, test.Reason),
                "Automatic confirmation enforces gateway provenance and optional login agreement.");
            if (test.Confirmed) Require(f.Store.Read().Profiles.Count == 1, "Trusted evidence confirms one profile.");
            else
            {
                Require(before.SequenceEqual(File.ReadAllBytes(f.StatePath)), "Refused automatic attempts preserve state bytes.");
                var preview = f.Refresh();
                Require(preview.State == test.State, "Whitelist absence or login mismatch does not invent general parser conflicts.");
                if (test.State == "candidate")
                {
                    f.Owner.Confirm(preview.SourceKey!, preview.EvidenceKey!);
                    Require(f.Store.Read().Profiles.Count == 1, "Manual confirmation retains the existing acceptance range.");
                }
            }
        }
    }

    private static void TrustedIdentityIncremental()
    {
        using var f = new Fixture();
        var selected = f.Select();
        f.Running(Start.AddMinutes(-1));
        File.AppendAllText(f.Log, new string('x', 32000) + "\n" + Line(Start));
        Require(f.Owner.TryAutoConfirm(selected.SourceKey!) == (false, "confirmRequired"), "First scan lacks a trusted gateway.");
        var reader = OwnerReader(f);
        var scans = reader.FullScanCount;
        var added = LoginLine(Start) + GatewayLine(Start);
        File.AppendAllText(f.Log, added);
        var bytes = reader.BytesRead;
        // The attempt and its commit guard stay incremental. After the commit the
        // source no longer needs a fresh baseline, so the post-confirm refresh opens
        // the current-session view once; attempts stop after confirmation.
        Require(f.Owner.TryAutoConfirm(selected.SourceKey!) == (true, null) && reader.FullScanCount == scans + 1,
            "A later trusted gateway confirms incrementally; only the post-confirm view rescans once.");
        // Attempt + commit guard stay incremental. The single post-confirm view is
        // one full scan, which reads the file about three times (parse, the existing
        // tail and prefix verification hashes); allow at most one such scan.
        Require(reader.BytesRead - bytes <= System.Text.Encoding.UTF8.GetByteCount(added) * 2 + 3 * 8192 +
            4 * new FileInfo(f.Log).Length, "Repeated commit validation never hashes the whole file.");
    }

    private static void TrustedIdentityCommit()
    {
        using var f = new Fixture();
        var selected = f.Select();
        f.Running(Start.AddMinutes(-1));
        File.AppendAllText(f.Log, GatewayLine(Start));
        var before = File.ReadAllBytes(f.StatePath);
        var result = f.Owner.TryAutoConfirm(selected.SourceKey!, confirm: (key, evidence) =>
        {
            File.AppendAllText(f.Log, LoginLine(Start, id: "999"));
            f.Owner.Confirm(key, evidence);
        });
        Require(result == (false, "handleChanged") && before.SequenceEqual(File.ReadAllBytes(f.StatePath)),
            "An appended mismatching login cannot pass the automatic commit guard.");
    }
}
