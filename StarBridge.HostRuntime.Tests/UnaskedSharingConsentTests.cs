using System.Reflection;
using System.Text.Json;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

// D563 (12-03, user): an account never asked about status sharing (consent
// null) is switched on by the client's one-time apply; a refusal stays, a pause
// or invisible is never resumed, and an account that already agreed is unchanged.
internal static class UnaskedSharingConsentTests
{
    internal static async Task Run()
    {
        await VerifyGrantReceipt();

        foreach (var pair in new[] { false, true })
        foreach (var scenario in new[] { "unasked", "refused", "agreed", "paused", "invisible", "disabled", "pending", "lateInvisible", "unsaved", "unsavedInvisible" })
        {
            var root = Path.Combine(Path.GetTempPath(), "unasked-consent-" + Guid.NewGuid().ToString("N"));
            try
            {
                var store = new LocalPrivacyStore(root);
                var owner = new BridgeAccountContext("test", "https://privacy.invalid", "unasked-consent-synthetic");
                var unsaved = scenario.StartsWith("unsaved", StringComparison.Ordinal);
                if (!unsaved) store.Save(owner, 0, Guid.NewGuid().ToString("N"), new(scenario != "disabled",
                    new(PlayerSharedStateFields.Presence, true, false, []), new(PlayerSharedStateFields.None, false), []), () => true);
                if (scenario == "refused") store.SetPublicationConsent(owner, 1, false, () => true);
                if (scenario == "agreed") store.SetPublicationConsent(owner, 1, true, () => true);
                if (scenario == "paused") store.SetPublicationPaused(owner, 1, true, () => true);
                var before = store.ReadPublicationMetadata(owner);
                var input = new PrivacyPublicationInput(owner, 1, "Synthetic", true, "LIVE",
                    new(new("connected", "US", "synthetic"), new("confirmed", "Test"), new("confirmed", "Test", "Test")),
                    AppPresenceConfirmed: true);
                var sends = 0;
                // "pending": the SCM session visibility is still awaiting
                // confirmation; "lateInvisible": invisible arrives (in memory
                // only) after the first check, before the write under the lock.
                var reads = 0;
                var applying = false;
                Func<StarBridge.HostRuntime.Settings.PublicationVisibilitySnapshot> visibility = () =>
                {
                    var n = Volatile.Read(ref applying) ? Interlocked.Increment(ref reads) : 0;
                    return scenario switch
                    {
                        "invisible" or "unsavedInvisible" => new(owner, 1, "", 3, PlayerPresenceVisibilityMode.Invisible, null),
                        "pending" => new(owner, 1, "", 1, PlayerPresenceVisibilityMode.Invisible, "privacy_publication.identity_pending"),
                        "lateInvisible" when n > 1 => new(owner, 1, "", 1, PlayerPresenceVisibilityMode.Invisible, null),
                        _ => new(owner, 1, "", 1, PlayerPresenceVisibilityMode.Online, null),
                    };
                };
                var confirms = 0;
                void Confirm(BridgeAccountContext _, long __) => Interlocked.Increment(ref confirms);
                var grant = new PublicationGrant();
                Task Send(PrivacyPublicationInput _, System.Text.Json.JsonElement __, CancellationToken ___)
                { Interlocked.Increment(ref sends); return Task.CompletedTask; }
                PrivacyPublicationStatus status;
                bool unaskedBefore, unaskedAfter;
                if (pair)
                {
                    using var publisher = new PrivacyPublicationPair(store, () => input, Send, startTimer: false,
                        confirmExplicitSharing: Confirm, visibilitySnapshot: visibility);
                    unaskedBefore = publisher.StatusFor(owner, 1).ConsentUnasked == true;
                    Volatile.Write(ref applying, true);
                    status = await publisher.ApplyAsync(owner, 1, store.Read(owner).Revision, default, grantUnasked: true, grant: grant);
                    unaskedAfter = publisher.StatusFor(owner, 1).ConsentUnasked == true;
                    await publisher.RetireAsync();
                }
                else
                {
                    using var publisher = new PrivacyPublication(store, () => input, Send, startTimer: false,
                        confirmExplicitSharing: Confirm, visibilitySnapshot: visibility);
                    unaskedBefore = publisher.StatusFor(owner).ConsentUnasked == true;
                    Volatile.Write(ref applying, true);
                    status = await publisher.ApplyAsync(owner, 1, store.Read(owner).Revision, default, grantUnasked: true, grant: grant);
                    unaskedAfter = publisher.StatusFor(owner).ConsentUnasked == true;
                }
                var after = store.ReadPublicationMetadata(owner);
                if (unsaved)
                {
                    // The probe answers without writing anything.
                    Check(store.Read(owner).Settings is null, scenario + " wrote no settings");
                    Check(grant.Blocked == (scenario == "unsavedInvisible"), scenario + " blocked " + grant.Blocked);
                }
                var label = (pair ? "pair " : "single ") + scenario;
                Check(unaskedBefore == (before.ConsentVersion is null), label + " reports unasked before");
                var grants = scenario is "unasked" or "pending";
                Check(after.ConsentVersion == (grants ? 1 : before.ConsentVersion), label + " consent " + after.ConsentVersion);
                Check(grant.Granted == grants, label + " granted by this apply");
                Check(grants ? confirms >= 1 : true, label + " session visibility confirmation requested");
                Check(status.ErrorCode != "privacy_local.conflict", label + " no lane conflict");
                if (scenario == "lateInvisible") Check(reads >= 2, label + " rechecked under the write lock (" + reads + ")");
                Check(after.PublicationPaused == before.PublicationPaused, label + " pause kept");
                Check(unaskedAfter == (after.ConsentVersion is null), label + " reports unasked after");
                // A pending identity grants consent but publishing still waits.
                var sending = scenario is "unasked" or "agreed";
                if (scenario != "pending") Check(sending ? sends >= 1 : sends == 0, label + " send count " + sends);
                // A refusal is a revocation: the pause check withdraws before any grant.
                if (scenario is "refused" or "lateInvisible")
                    Check(status.State == "withdrawn", label + " withdrawn " + status.State);
                if (scenario == "disabled")
                    Check(status.ErrorCode == "privacy_publication.consent_required", label + " disabled reported");
            }
            finally
            {
                try { Directory.Delete(root, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
    }

    private static async Task VerifyGrantReceipt()
    {
        foreach (var errorAfterGrant in new[] { null, "privacy_local.write_failed",
            "privacy_publication.refresh_required", "privacy_local.conflict" })
        {
            var root = Directory.CreateTempSubdirectory("sb-grant-receipt-").FullName;
            var owner = AccountDispatchConcurrencyTests.Probe.Owner;
            var host = DispatchProxy.Create<IAccountBridgeHost, ReceiptHost>();
            using var runtime = new AccountBridgeRuntime(host);
            using var requestCancellation = new CancellationTokenSource();
            var store = new LocalPrivacyStore(root);
            var input = new PrivacyPublicationInput(owner, 1, "Synthetic", true, "LIVE",
                GameLogSessionSnapshot.Empty, AppPresenceConfirmed: true);
            var officialStarted = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseOfficial = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var officialApplied = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            async Task Send(PrivacyPublicationInput publicationInput, JsonElement payload, CancellationToken token)
            {
                if (!payload.TryGetProperty("officialFleet", out _)) return;
                officialStarted.TrySetResult(token);
                await releaseOfficial.Task.WaitAsync(token);
            }

            using var pair = new PrivacyPublicationPair(store, () => input, Send, startTimer: false,
                confirmExplicitSharing: (_, _) =>
                {
                    if (errorAfterGrant is not null) throw new LocalPrivacyException(errorAfterGrant);
                });
            pair.StatusChanged += () =>
            {
                if (pair.OfficialStatus.State == "applied") officialApplied.TrySetResult();
            };
            // Install a real publisher pair with a controllable writer in the
            // runtime so the assertions cover the serialized bridge response.
            typeof(AccountBridgeRuntime).GetField("_privacyPublication", BindingFlags.Instance | BindingFlags.NonPublic)!
                .SetValue(runtime, pair);
            var timeout = TimeSpan.FromSeconds(5);
            Task<BridgeDispatchBatch>? reply = null;
            try
            {
                var saved = store.Save(owner, 0, Guid.NewGuid().ToString("N"),
                    new(true, new(PlayerSharedStateFields.Presence, true, false, []), new(0, false),
                        OfficialFleet: new(new("fixture", 1, "SYNTHETIC", "scm-observed-membership-row-v1:1"),
                            PlayerSharedStateFields.Presence, "initial", Guid.NewGuid().ToString("N"))), () => true);
                reply = runtime.DispatchAsync(BridgeEnvelope.Request("privacy.applyPublication", Guid.NewGuid().ToString("N"),
                    host.Generation, new { schemaVersion = 1, expectedRevision = saved.Revision, grantUnasked = true }, owner),
                    requestCancellation.Token).AsTask();
                var officialToken = errorAfterGrant is null ? await officialStarted.Task.WaitAsync(timeout) : default;
                var response = (await reply.WaitAsync(timeout)).Response;
                Check(store.ReadPublicationMetadata(owner).ConsentVersion == 1, "consent was written before the reply");
                if (errorAfterGrant == "privacy_local.write_failed")
                {
                    Check(response.Error?.Code == errorAfterGrant, "write_failed after durable consent reaches the bridge response");
                    continue;
                }
                Check(response.Status == BridgeResponseStatuses.Ok &&
                    response.Payload.GetProperty("consentGranted").GetBoolean(), "bridge reply carries the grant receipt");
                if (errorAfterGrant is null)
                {
                    Check(!officialApplied.Task.IsCompleted, "receipt arrives before the official send completes");
                    requestCancellation.Cancel();
                    Check(!officialToken.IsCancellationRequested, "request cancellation does not cancel durable official work");
                    releaseOfficial.TrySetResult();
                    await officialApplied.Task.WaitAsync(timeout);
                }
            }
            finally
            {
                releaseOfficial.TrySetResult();
                try { if (reply is not null) await reply.WaitAsync(timeout); }
                finally
                {
                    await pair.RetireAsync().WaitAsync(timeout);
                    Directory.Delete(root, recursive: true);
                }
            }
        }
    }

    public class ReceiptHost : AccountDispatchConcurrencyTests.Probe
    {
        protected override object? Invoke(MethodInfo? method, object?[]? args) =>
            method?.Name == "get_GameplayTimeContext" ? Owner : base.Invoke(method, args);
    }

    // D564 (12-03, user): a scope never saved notifies community members and
    // friends (6); a scope the user saved, even organization-only (2), stays.
    internal static void FriendOnlineScopeDefault()
    {
        foreach (var saved in new int?[] { null, 2, 0, 7 })
        {
            var root = Path.Combine(Path.GetTempPath(), "activity-scope-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            try
            {
                File.WriteAllText(Path.Combine(root, "notification.settings.json"), saved is null
                    ? "{\"EnablePlayerActivityNotifications\":true}"
                    : "{\"EnablePlayerActivityNotifications\":true,\"PlayerActivityScope\":" + saved + "}");
                var scope = new StarBridge.HostRuntime.Notifications.PlayerActivityPreferencesStore(root).Read().Value.Scope;
                Check(scope == (saved ?? 6), "scope " + (saved?.ToString() ?? "missing") + " -> " + scope);
            }
            finally { try { Directory.Delete(root, true); } catch (IOException) { } }
        }
        var fresh = Path.Combine(Path.GetTempPath(), "activity-scope-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(fresh);
        try { Check(new StarBridge.HostRuntime.Notifications.PlayerActivityPreferencesStore(fresh).Read().Value.Scope == 6, "no file -> 6"); }
        finally { try { Directory.Delete(fresh, true); } catch (IOException) { } }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
