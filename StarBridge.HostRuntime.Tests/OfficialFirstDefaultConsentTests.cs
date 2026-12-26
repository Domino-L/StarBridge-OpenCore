using System.Text.Json;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

internal static class OfficialFirstDefaultConsentTests
{
    internal static async Task Run()
    {
        foreach (var scenario in new[] { "new", "new-own", "new-own-none", "new-own-bad", "unasked", "unasked-room-draft", "revoked", "paused", "invisible", "disabled" })
        {
            var root = Path.Combine(Path.GetTempPath(), "consent-b-" + Guid.NewGuid().ToString("N"));
            var store = new LocalPrivacyStore(root);
            var owner = new BridgeAccountContext("test", "https://privacy.invalid", "consent-b-synthetic");
            var target = new OfficialFleetRealtimeTarget("synthetic", 7, "TEST", "scm-observed-membership-row-v1:1");
            if (scenario == "unasked")
            {
                Directory.CreateDirectory(root);
                File.WriteAllText(Path.Combine(root, "onboarding.complete"), "");
                Check(!store.NeedsFirstChoice(owner) && store.Read(owner).Settings is null,
                    "returning account has no privacy file and no global consent");
            }
            if (scenario != "unasked" && !scenario.StartsWith("new", StringComparison.Ordinal))
            {
                store.Save(owner, 0, Guid.NewGuid().ToString("N"), new(scenario != "disabled",
                    new(PlayerSharedStateFields.None, false, false, []), scenario == "unasked-room-draft"
                        ? RoomPrivacySettings.FirstUseDefaults : new(PlayerSharedStateFields.None, false), []), () => true);
                if (scenario == "revoked") store.SetPublicationConsent(owner, 1, false, () => true);
                if (scenario == "paused") store.SetPublicationPaused(owner, 1, true, () => true);
            }
            var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (owner, 1L),
                (_, _, _) => Task.FromResult(new OfficialRealtimeContextWire(4, "officialFleet:7", target, null, "initial", true)), () => true);
            var first = (await bridge.DispatchAsync(BridgeEnvelope.Request("privacy.officialFleetRead",
                Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 }, owner), default)).Response;
            Check(first.Payload.GetProperty("choiceRequired").GetBoolean(), "never-chosen member");
            var reference = first.Payload.GetProperty("contextRef").GetString();
            var operation = Guid.NewGuid().ToString("N");
            var saved = (await bridge.DispatchAsync(BridgeEnvelope.Request("privacy.officialFleetSave",
                Guid.NewGuid().ToString("N"), 1, scenario switch
                {
                    "new-own" => new { schemaVersion = 1, contextRef = reference, expectedRevision = 0L, operationId = operation, fields = 5, ownChoice = true },
                    "new-own-none" => new { schemaVersion = 1, contextRef = reference, expectedRevision = 0L, operationId = operation, fields = 0, ownChoice = true },
                    "new-own-bad" => new { schemaVersion = 1, contextRef = reference, expectedRevision = 0L, operationId = operation, fields = 15, ownChoice = "true" },
                    _ => (object)new { schemaVersion = 1, contextRef = reference, expectedRevision = store.Read(owner).Revision, operationId = operation, fields = 15 }
                }, owner), default)).Response;
            var sends = 0;
            var input = new PrivacyPublicationInput(owner, 1, "Synthetic", true, "LIVE",
                new(new("connected", "US", "synthetic"), new("confirmed", "Test"), new("confirmed", "Test", "Test")),
                AppPresenceConfirmed: true);
            using var publisher = new PrivacyPublication(store, () => input, (_, _, _) => { sends++; return Task.CompletedTask; },
                startTimer: false, visibility: () => scenario == "invisible" ? PlayerPresenceVisibilityMode.Invisible : PlayerPresenceVisibilityMode.Online);
            if (scenario == "new")
            {
                // A new installation that has not answered: he went to settings from the question, then opened the main fleet page.
                // Saved, the choice would count as his answer, and the client would switch sharing on as for a returning account.
                if (saved.Status == "ok" && !store.NeedsFirstChoice(owner))
                    await publisher.ApplyAsync(owner, 1, store.Read(owner).Revision, default, grantUnasked: true);
                Check(!store.HasPublicationConsent(owner) && sends == 0,
                    "sharing was switched on without an answer, fields " + (int?)store.Read(owner).Settings?.OfficialFleet?.Fields + ", sends " + sends);
                Check(saved.Error?.Code == "privacy_publication.consent_required", "refused: " + (saved.Error?.Code ?? saved.Status));
                Check(store.NeedsFirstChoice(owner) && store.Read(owner).Settings is null && !Directory.Exists(root),
                    "nothing is saved, no file is left and he is still asked");
                continue;
            }
            if (scenario == "new-own-bad")
            {
                Check(saved.Status != "ok" && !Directory.Exists(root), "only true marks his own choice");
                continue;
            }
            if (scenario is "new-own" or "new-own-none")
            {
                // He chose it himself in settings: stored, but choosing the main fleet does not switch sharing on.
                var fields = scenario == "new-own" ? 5 : 0;
                Check(saved.Status == "ok" && (int)store.Read(owner).Settings!.OfficialFleet!.Fields == fields,
                    "his own main fleet choice is stored: " + (saved.Error?.Code ?? saved.Status));
                Check(!store.Read(owner).Settings!.PublicationEnabled, "sharing stays off");
                await publisher.ApplyAsync(owner, 1, store.Read(owner).Revision, default, grantUnasked: true);
                Check(!store.HasPublicationConsent(owner) && sends == 0, "nothing is shared without his confirmation");
                // Switched on in settings, the choice he made is what applies.
                store.Save(owner, 1, Guid.NewGuid().ToString("N"), store.Read(owner).Settings! with { PublicationEnabled = true }, () => true);
                await publisher.ApplyAsync(owner, 1, 2, default);
                Check(store.HasPublicationConsent(owner) && (int)store.Read(owner).Settings!.OfficialFleet!.Fields == fields, "switched on later, his choice is kept");
                continue;
            }
            Check(saved.Status == "ok" && !store.HasPublicationConsent(owner), "default save alone does not consent");
            var before = store.ReadPublicationMetadata(owner);
            // The client does not apply while the saved publication switch is off.
            if (store.Read(owner).Settings!.PublicationEnabled)
                await publisher.ApplyAsync(owner, 1, store.Read(owner).Revision, default, preservePause: true, firstOfficialDefault: true);
            var after = store.ReadPublicationMetadata(owner);
            Check(sends == 0, scenario + " send count");
            Check(after.ConsentVersion == before.ConsentVersion &&
                after.PublicationPaused == before.PublicationPaused, scenario + " consent and pause");
            Check((int)store.Read(owner).Settings!.OfficialFleet!.Fields == 15, "all four retained");
            if (scenario == "unasked")
            {
                var settings = store.Read(owner).Settings!;
                Check(settings.Room == new RoomPrivacySettings(0, false), "unasked room stays off");
                var payload = PrivacyPublicationPayload.Build(input, settings, false);
                Check(payload.GetProperty("roomSharedStateFields").GetInt32() == 0 &&
                    !payload.GetProperty("roomMembersCanView").GetBoolean(), "no room publication fields or audience");
            }
        }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
