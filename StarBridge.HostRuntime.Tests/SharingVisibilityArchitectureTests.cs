using System.Text.RegularExpressions;

// Source inventory is deliberately closed: adding a read requires reviewing its
// observation/persistence path and adding a behavioral case, not just an out var.
internal static partial class SharingReviewRegressionTests
{
    private static Task VisibilityReadArchitecture()
    {
        VerifyVisibilitySourceLayouts();
        var sourceRoot = VisibilitySourceDirectory(HostTestSource.Root);
        var sources = Directory.EnumerateFiles(sourceRoot, "*.cs", SearchOption.AllDirectories)
            .Where(p => !Path.GetRelativePath(sourceRoot, p).Split(Path.DirectorySeparatorChar).Any(s => s is "obj" or "bin"))
            .ToDictionary(p => Path.GetRelativePath(sourceRoot, p).Replace('\\', '/'), File.ReadAllText);
        VerifyVisibilitySources(sources);
        var raw = typeof(StarBridge.HostRuntime.Account.ScmAccountBridgeHost).GetProperty("RealtimePresenceStatus",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
        Check(raw?.GetMethod?.IsPrivate == true, "raw realtime status must not be accessible outside its owner");
        var provider = typeof(StarBridge.HostRuntime.Privacy.PrivacyPublication).GetField("_visibilitySnapshot",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
        Check(provider is { IsPrivate: true, IsInitOnly: true }, "raw snapshot delegate must remain private and readonly");
        foreach (var (file, from, to) in new[] {
            ("Privacy/PrivacyPublication.Visibility.cs", "var snapshot = ReadVisibility(input);", "var snapshot = _visibilitySnapshot();"),
            ("Privacy/PrivacyPublication.cs", "var choiceVisibility = ReadVisibility(input);", "_ = ReadVisibility(input);"),
            ("Privacy/PrivacyPublication.cs", "out var failureVisibility", "out _"),
            ("Privacy/PrivacyPublication.cs", "var snapshot = _visibilitySnapshot();", "_ = _visibilitySnapshot();"),
            ("Privacy/PrivacyPublication.cs", "ObserveVisibility(snapshot);", "// discarded snapshot"),
            ("Settings/PresenceVisibilityBridge.cs", "observeVisibility?.Invoke(snapshot, wakePublication);", "// discarded snapshot"),
            ("Privacy/PrivacyPublication.cs", "var snapshot = _visibilitySnapshot();", "var snapshot = _visibilitySnapshot(); _ = _visibilitySnapshot.Invoke();"),
            ("Privacy/PrivacyPublication.cs", "var snapshot = _visibilitySnapshot();", "var snapshot = _visibilitySnapshot(); _visibilitySnapshot();"),
            ("Privacy/PrivacyPublication.cs", "var snapshot = _visibilitySnapshot();", "var snapshot = _visibilitySnapshot(); _ = _visibilitySnapshot?.Invoke();"),
            ("Settings/PresenceVisibilityBridge.cs", "var observed = realtimeStatus?.Invoke();", "var observed = realtimeStatus?.Invoke(); realtimeStatus();"),
            ("Settings/PresenceVisibilityBridge.cs", "var observed = realtimeStatus?.Invoke();", "var observed = realtimeStatus?.Invoke(); _ = realtimeStatus.Invoke();"),
            ("Account/ScmAccountBridgeHost.Privacy.cs", "var snapshot = ReadObservedPublicationVisibility();", "var snapshot = ReadObservedPublicationVisibility(); _ = RealtimePresenceStatus;"),
            ("AccountBridgeRuntime.cs", "var snapshot = _presenceVisibility?.ReadPublicationSnapshot();", "var snapshot = _presenceVisibility?.ReadPublicationSnapshot(); _ = appScm.RealtimePresenceStatus;"),
            ("Account/ScmAccountBridgeHost.Realtime.cs", "notifyInvisible = record(owner, generation, WriteObservation);", "WriteObservation();"),
            ("Privacy/PrivacyPublicationPair.cs", "writeObservation();", "// discarded observation"),
        }) {
            Check(sources[file].Contains(from), "mutation anchor must exist: " + from);
            var mutated = new Dictionary<string, string>(sources) { [file] = sources[file].Replace(from, to) };
            var rejected = false;
            try { VerifyVisibilitySources(mutated); } catch { rejected = true; }
            Check(rejected, "source guard must reject mutation: " + from);
        }
        return Task.CompletedTask;
    }

    private static string VisibilitySourceDirectory(string root)
    {
        var source = Path.Combine(root, "StarBridge.HostRuntime");
        if (!File.Exists(Path.Combine(source, "StarBridge.HostRuntime.csproj")) ||
            !File.Exists(Path.Combine(source, "Privacy", "PrivacyPublication.cs")))
            throw new InvalidOperationException("Host visibility source is required in " + root);
        return source;
    }

    private static void VerifyVisibilitySourceLayouts()
    {
        var root = Directory.CreateTempSubdirectory("visibility-source-layout-").FullName;
        try
        {
            MarkTestCheckout(root);
            var source = Path.Combine(root, "StarBridge.HostRuntime");
            Directory.CreateDirectory(Path.Combine(source, "Privacy"));
            File.WriteAllText(Path.Combine(source, "StarBridge.HostRuntime.csproj"), "<Project />");
            File.WriteAllText(Path.Combine(source, "Privacy", "PrivacyPublication.cs"), "// fixture");
            foreach (var layout in new[] { "StarBridge.HostRuntime.Tests/bin/Release/net8.0", "_cxbuild/artifacts/bin/StarBridge.HostRuntime.Tests/release", "slice/tests/bin" })
            {
                var start = Directory.CreateDirectory(Path.Combine(root, layout)).FullName;
                Directory.CreateDirectory(Path.Combine(Directory.GetParent(start)!.FullName, "StarBridge.HostRuntime"));
                Check(VisibilitySourceDirectory(HostTestSource.FindRoot(start)) == source, "source discovery ignores artifact siblings: " + layout);
            }
            var nested = Path.Combine(root, "nested-export");
            MarkTestCheckout(nested);
            var nestedOutput = Directory.CreateDirectory(Path.Combine(nested, "bin")).FullName;
            Check(HostTestSource.FindRoot(nestedOutput) == nested, "the nearest checkout owns its source lookups");
            try { VisibilitySourceDirectory(HostTestSource.FindRoot(nestedOutput)); }
            catch (InvalidOperationException) { return; }
            throw new Exception("missing source must fail closed at the nested checkout");
        }
        finally { Directory.Delete(root, true); }
    }

    private static void MarkTestCheckout(string root)
    {
        var folder = Directory.CreateDirectory(Path.Combine(root, "StarBridge.HostRuntime.Tests")).FullName;
        File.WriteAllText(Path.Combine(folder, "StarBridge.HostRuntime.Tests.csproj"), "<Project />");
    }

    private static void VerifyVisibilitySources(Dictionary<string, string> sources)
    {
        var expected = new Dictionary<string, string[]> {
            ["AccountBridgeRuntime.cs"] = [
                "visibilitySnapshot: visibility is null ? null : () => _presenceVisibility!.ReadPublicationSnapshot(wakePublication: false),",
                "var snapshot = _presenceVisibility?.ReadPublicationSnapshot();"
            ],
            ["Account/ScmAccountBridgeHost.Privacy.cs"] = [
                "!HasObservedAppPresence(input))",
                "internal bool HasObservedAppPresence(PrivacyPublicationInput input)",
                "var snapshot = ReadObservedPublicationVisibility();"
            ],
            // ROOMLEASE: only a fresh account ACK can renew membership. The
            // publisher still observes invisibility first, even during admission.
            ["Account/ScmAccountBridgeHost.RoomKeepalive.cs"] = [
                "RealtimePresenceStatus is not (1 or 2) || Generation != generation ||"
            ],
            ["Account/ScmAccountBridgeHost.Realtime.cs"] = [
                // RTGRACE: only Flutter self display may use grace.
                "private int? ReadSelfGrace(long generation)",
                // Resolve a concurrent same-status reconnect only for the self response.
                "private int? ReadSelfDisplay(long generation)",
                "return RealtimePresenceStatus ?? ReadSelfGrace(generation);",
                "private int? RealtimePresenceStatus",
                "_publicationVisibility = create(() => RealtimePresenceStatus);",
                "_publicationVisibility.SelfDisplayFallback = ReadSelfDisplay;",
                "internal PublicationVisibilitySnapshot? ReadObservedPublicationVisibility(bool wakePublication = true)",
                "=> _publicationVisibility?.ReadPublicationSnapshot(wakePublication: wakePublication);",
                // CONSENT-STATE #6: the raw read only deduplicates the transport event.
                "var live = RealtimePresenceStatus;",
                "else _ = ReadObservedPublicationVisibility(wakePublication: false);"
            ],
            // D487 item 2 (11-30): rally online reporting stops when invisible/offline.
            // Read-only (no wake, no capture); covered by OverlayFleetReaderTests.RunRallyPrivacy,
            // RunRallyConsentRevoked, RunRallyVisibilityBeforeSend, RunRallyVisibilityDuringRead and RunRallyOnlineResumes.
            ["Account/ScmAccountBridgeHost.OfficialFleetRally.cs"] = [
                "if (_publicationVisibility?.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false) is not"
            ],
            // CONSENT-STATE general rule 5 (12-04): the one send-time consent check reads
            // visibility read-only (no wake, no capture) to refuse widening while invisible.
            // Covered by the CONSENT-STATE #26/#35-#40/#43 invisible cases.
            ["Account/ScmAccountBridgeHost.SharedPublication.cs"] = [
                "if (RealtimePresenceStatus == 3 ||",
                "_publicationVisibility?.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false) is"
            ],
            ["Account/ScmAccountBridgeHost.RoomAvatarTargets.cs"] = [
                "return member with { PresenceText = ReadObservedPublicationVisibility()?.Observation switch {"
            ],
            ["Privacy/PrivacyPublication.cs"] = [
                "var choiceVisibility = ReadVisibility(input);",
                "var visibility = ReadVisibility(input);",
                "var visibility = ReadVisibility(observed);",
                "snapshot ??= ReadVisibility(input);",
                "if (!CanRetainHeartbeat(input, saved.Revision, visibility, out var admissionVisibility))",
                "retainHeartbeat = CanRetainHeartbeat(input, saved.Revision, sentVisibility, out var failureVisibility);",
                "private Settings.PublicationVisibilitySnapshot ReadVisibility(PrivacyPublicationInput? input)",
                "var snapshot = _visibilitySnapshot();",
                "private bool CanRetainHeartbeat(PrivacyPublicationInput input, long revision, PlayerPresenceVisibilityMode visibility,",
                "snapshot = ReadVisibility(input);",
                // Idle-wakeup regression: fresh policy AFTER observing visibility at admission.
                "var current = _current(); var policy = _store.ReadPublicationSnapshot(input.Owner); var saved = policy.Snapshot;",
                "var snapshot = ReadVisibility(input);"
            ],
            // These read local policy/consent, not server presence mode. They are
            // still inventoried; IdleWakeupTests verifies scope and admission freshness.
            ["Privacy/LocalPrivacyStore.cs"] = [
                "internal PublicationReadSnapshot ReadPublicationSnapshot(BridgeAccountContext owner)"
            ],
            ["Privacy/PublicationReadRound.cs"] = [
                "_snapshots[owner] = snapshot = store.ReadPublicationSnapshot(owner);"
            ],
            // CX-074 friend sharing (11-27): invisible/offline (or an unreadable mode)
            // withdraws at once. Covered by "FriendSharing privacy withdraws immediately
            // and restarts when visible".
            ["Privacy/FriendSharingRuntime.cs"] = [
                "_lastRead != default, ReadVisibility());",
                "private PlayerPresenceVisibilityMode ReadVisibility()",
                "private bool RequiresOffline() => FriendSharingPublicationSnapshot.RequiresOffline(ReadVisibility());"
            ],
            ["Privacy/PrivacyPublication.Visibility.cs"] = [
                "var snapshot = visibility ?? ReadVisibility(input);",
                "policy ??= _store.ReadPublicationSnapshot(input.Owner);",
                "var snapshot = ReadVisibility(input);"
            ],
            ["Account/ScmAccountBridgeHost.Presence.cs"] = [
                // An accepted PUT receipt is latched under the realtime observation gate.
                "_ = _publicationVisibility?.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false);"
            ],
            ["Settings/PresenceVisibilityBridge.cs"] = [
                "var snapshot = ReadPublicationSnapshot(wakePublication: false, captureForPublication: false);",
                // M04f bridgeOverlay verifies that this device-local hide decision retains
                // definite invisible evidence for publication even without a settings read.
                "var (observed, hidden) = ReadRealtimeObservation(scope);",
                "private (int? Status, bool Hidden) ReadRealtimeObservation((BridgeAccountContext? Owner, long Generation) scope)",
                "var observed = realtimeStatus?.Invoke();",
                "public PlayerPresenceVisibilityMode PublicationMode => ReadPublicationSnapshot().Mode;",
                "internal PublicationVisibilitySnapshot ReadPublicationSnapshot(bool wakePublication = true, bool captureForPublication = true)",
                "var (observed, _) = ReadRealtimeObservation(scope);",
                "var snapshot = ReadPublicationSnapshot();",
                // Display fallback is applied only after the live snapshot has been observed.
                "var display = snapshot.Observation ?? (setting ? null : SelfDisplayFallback?.Invoke(scope.Generation));"
            ]
        };
        const string readPattern = @"\bReadSelfDisplay\b|SelfDisplayFallback\s*(?:\??\.Invoke)?\s*\(|\b(ReadSelfGrace|ReadVisibility|ReadPublicationSnapshot|ReadRealtimeObservation|CanRetainHeartbeat|ReadObservedPublicationVisibility|HasObservedAppPresence)\s*\(|_visibilitySnapshot\s*(\??\.Invoke)?\s*\(|realtimeStatus\s*(\??\.Invoke)?\s*\(|\bRealtimePresenceStatus\b";
        foreach (var (file, text) in sources) {
            var reads = text.Split('\n').Select(l => l.Trim()).Where(l => Regex.IsMatch(l, readPattern)).ToArray();
            if (reads.Length == 0 && !expected.ContainsKey(file)) continue;
            Check(expected.TryGetValue(file, out var approved) && reads.SequenceEqual(approved!),
                "unreviewed/discarded visibility read in " + file);
        }
        // CX-074: the hangar defaults read through the shared observed publication gate.
        // SharingDefaultsTests.HangarConsentReceiptAndNotice exercises pause before writes.
        Check(sources["AccountBridgeRuntime.HangarSharingDefaults.cs"].Contains(
                  "host.ConfigureHangarSharingDefaults(defaults, privacy, publication.IsPositivePublicationAllowed,") &&
              sources["Account/ScmAccountBridgeHost.HangarSharingDefaults.cs"].Contains(
                  "defaults.PublicationAllowed(owner, generation);") &&
              sources["Account/ScmAccountBridgeHost.HangarSharingDefaults.cs"].Contains("community: null,"),
            "default hangar writes must honor the shared publication gate");
        // D487 B: the overlay reads the existing privacy-projected page and checks its
        // deadline before each publication. Covered by RunExpiredEarlierPage,
        // RunCrossPagePresenceRevoked, RunRosterDeadlineTolerance,
        // RunExpiredViewerPageClearsSameServerProof and RunRosterExpiresDuringChatMerge.
        // BUILD128: directory self presentation consumes only the verified viewer and observed member identities.
        var fleetRuntime = sources["Account/ScmAccountBridgeHost.OfficialFleetRuntimeMembers.cs"];
        Check(fleetRuntime.Contains("FindOfficialFleetViewerAsync(context, generation, use, token)") &&
            fleetRuntime.Contains("SelectOfficialFleetSelf(identities, viewer)") &&
            fleetRuntime.Contains("identities, self))"), "runtime self identity requires the approved viewer read");
        var fleetOverlay = sources["Account/ScmAccountBridgeHost.OverlayFleet.cs"];
        Check(fleetOverlay.Contains("ReadOfficialFleetRuntimeMembersCoreAsync(") &&
            fleetOverlay.Contains("OfficialFleetServerClock.IsExpired(until, now)") &&
            fleetOverlay.Contains("if (Expired(row.Deadline)) return ClearOverlayFleetRealtime(row.Member);") &&
            fleetOverlay.Contains("row.Member.IsSelf && row.Deadline is not null && !Expired(row.Deadline)") &&
            fleetOverlay.Contains("var roster = CurrentRoster();") &&
            fleetOverlay.Contains("ProjectOverlayFleetCommunication(CurrentRoster(),"),
            "fleet overlay publication must use current projected fields");
        var publication = sources["Privacy/PrivacyPublication.cs"];
        Check(Regex.IsMatch(publication, @"var snapshot = _visibilitySnapshot\(\);\s*ObserveVisibility\(snapshot\);"),
            "raw publication snapshot must immediately enter the observer");
        Check(!Regex.IsMatch(publication, @"CanRetainHeartbeat\([^;{}]*out\s+_\s*\)", RegexOptions.Singleline),
            "heartbeat visibility must never be discarded");
        Check(Regex.IsMatch(sources["Settings/PresenceVisibilityBridge.cs"],
            @"observeVisibility\?\.Invoke\(snapshot, wakePublication\);\s*return snapshot;"),
            "all bridge results must notify before projecting mode/observation");
        Check(sources["AccountBridgeRuntime.cs"].Contains("observeVisibility: _privacyPublication.ObserveVisibility"),
            "production bridge must wire the durable visibility observer");
        Check(sources["AccountBridgeRuntime.cs"].Contains("ConfigurePublicationVisibility(CreateVisibility, _privacyPublication.RecordRealtimeInvisible)") &&
              Regex.IsMatch(sources["Account/ScmAccountBridgeHost.Realtime.cs"],
                  @"if \(status == 3 && _recordRealtimeInvisible is \{ \} record\)\s*notifyInvisible = record\(owner, generation, WriteObservation\);") &&
              Regex.IsMatch(sources["Privacy/PrivacyPublicationPair.cs"],
                  @"lock \(_store\.PublicationObservationGate\)\s*\{\s*writeObservation\(\);\s*_ordinary\.ObserveVisibility\(snapshot\);\s*_official\.ObserveVisibility\(snapshot\);\s*\}\s*return \(\) => NotifyVisibilityObserved\(snapshot\);"),
            "realtime invisibility must record the raw observation and both pauses before notifying");
        var writers = sources.Where(p => Path.GetFileName(p.Key).StartsWith("PrivacyRelayWriter", StringComparison.Ordinal))
            .Select(p => p.Value).ToArray();
        Check(writers.Sum(t => Regex.Matches(t, @"SendAdmittedAsync\(").Count) == 5,
            "writer admission inventory changed; cover every new positive route");
        Check(writers.Sum(t => Regex.Matches(t, @"current\?\.Invoke\(\)").Count) == 2,
            "writer callback inventory changed; cover final admission and official receipt recheck");
    }
}
