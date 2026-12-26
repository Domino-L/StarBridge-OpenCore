using System.Reflection;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Storage;
using StarBridge.NativeBridge;
using HangarResult = StarBridge.HostRuntime.Communities.CommunityClient.HangarDefaultResult;

// Changing an overlay setting before the first sign-in writes desktop.config, the file that used to tell a returning
// user. Whoever started new here is still asked before anything is shared; D563 stays for whoever came from an older version.
internal static class NewInstallAsksFirstTests
{
    private static readonly BridgeAccountContext Owner = new("test", "https://privacy.invalid", "new-install-asks-first");
    private static readonly OfficialFleetRealtimeTarget Target = new("synthetic", 7, "TEST", "scm-observed-membership-row-v1:1");

    internal static Task Fresh() => New(overlay: false, restart: false);
    internal static Task OverlayFirst() => New(overlay: true, restart: false);
    internal static Task OverlayFirstThenRestart() => New(overlay: true, restart: true);
    internal static Task DataDeletedThenOverlayFirst() => New(overlay: true, restart: false, deleted: true);

    // The second installer finds the first one registered and calls itself an update; nothing has been used yet.
    internal static async Task InstalledTwice()
    {
        await New(overlay: true, restart: false, kind: "update");
        await New(overlay: true, restart: true, kind: "update");
    }

    internal static async Task MarkNotWritten()
    {
        await New(overlay: true, restart: false, blocked: true);
        await New(overlay: true, restart: false, kind: "update", blocked: true);
    }

    private static async Task New(bool overlay, bool restart, bool deleted = false, string kind = "fresh", bool blocked = false)
    {
        using var root = new Root();
        if (deleted)
        {
            // He had switched his main fleet off here, then uninstalled with "delete my data".
            _ = new FirstUseStartupReader(root.Path, () => new("fresh", "0.7.5"));
            SaveOverlay(root.Path);
            var old = new LocalPrivacyStore(root.Path);
            old.Save(Owner, 0, Guid.NewGuid().ToString("N"), LocalPrivacySettings.EditorDefaults with
            {
                OfficialFleet = new(Target, PlayerSharedStateFields.None, "initial", Guid.NewGuid().ToString("N"))
            }, () => true);
            Directory.Delete(root.Path, true);
            Directory.CreateDirectory(root.Path);
        }
        // A file where the folder of the marks belongs: none of them can be written.
        if (blocked) File.WriteAllText(System.IO.Path.Combine(root.Path, FirstUseStartupReader.MarkerDirectory), "synthetic");
        Check(Start(root.Path, kind).EnsureRecorded() != blocked, "the start is recorded");
        if (overlay) SaveOverlay(root.Path);
        if (restart) _ = new FirstUseStartupReader(root.Path, () => new("update", "0.8.1"));

        var store = new LocalPrivacyStore(root.Path);
        var sends = 0;
        using var publisher = Publisher(store, () => Interlocked.Increment(ref sends));
        await SignIn(store, publisher);

        // Everything that starts by itself after a sign-in: room and status, friends, activity, main fleet, its ships.
        await publisher.TickAsync();
        var fleetReads = 0;
        await FleetDefault(store, () => fleetReads++);
        var friends = DispatchProxy.Create<IFriendSharingRemote, Untouched>();
        var events = DispatchProxy.Create<IEventSharingRemote, Untouched>();
        var defaults = new SharingDefaultsInitializer(new SharingDefaultsStore(root.Path), friends, events, () => (Owner, 1),
            (owner, _) => store.HasPublicationConsent(owner));
        await defaults.InitializeAsync(default);
        var ships = 0;
        await defaults.InitializeHangarAsync(Owner, 1, () => publisher.IsPositivePublicationAllowed(Owner, 1), community: null,
            (current, _, _, _) =>
            {
                current();
                ships++;
                return Task.FromResult<(string?, HangarResult)>(("test.org", HangarResult.Applied));
            }, () => { }, default);

        Check(sends == 0, "room and status: sent before the answer");
        Check(((Untouched)(object)friends).Calls == 0, "friends: reached before the answer");
        Check(((Untouched)(object)events).Calls == 0, "activity: reached before the answer");
        Check(fleetReads == 0, "main fleet: reached before the answer");
        Check(ships == 0, "ships: shared before the answer");
        Check(store.Read(Owner).Revision == 0 && !Directory.Exists(System.IO.Path.Combine(root.Path, "privacy-local-v1")),
            "this computer: a choice was saved before the answer");
        Check(publisher.StatusFor(Owner).FirstUseRequired == true, "the question is still open");

        // The answer is his, and it is asked once.
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), LocalPrivacySettings.EditorDefaults with { PublicationEnabled = false }, () => true);
        store.SetPublicationConsent(Owner, 1, false, () => true);
        Check(new LocalPrivacyStore(root.Path) is var later && !later.NeedsFirstChoice(Owner) && later.IsPublicationRevoked(Owner),
            "a refusal is kept and not asked again");
    }

    internal static async Task ReturningUserIsNotAsked()
    {
        foreach (var file in new[] { "desktop.config", "onboarding.complete", "onboarding-introduction.read" })
        foreach (var kind in new[] { "update", "fresh" })
        {
            using var root = new Root();
            File.WriteAllText(System.IO.Path.Combine(root.Path, file), file == "desktop.config" ? "{}" : "synthetic");
            _ = new FirstUseStartupReader(root.Path, () => new(kind, "0.8.0"));
            SaveOverlay(root.Path);
            _ = new FirstUseStartupReader(root.Path, () => new("update", "0.8.1"));
            Check(!new LocalPrivacyStore(root.Path).NeedsFirstChoice(Owner), "returning user, " + kind + " with " + file);
        }

        // An update on a root that only has another account's sharing choice: somebody has used it.
        using (var other = new Root())
        {
            new LocalPrivacyStore(other.Path).Save(Owner with { Subject = "someone-else" }, 0, Guid.NewGuid().ToString("N"),
                LocalPrivacySettings.EditorDefaults, () => true);
            _ = Start(other.Path, "update");
            SaveOverlay(other.Path);
            Check(!new LocalPrivacyStore(other.Path).NeedsFirstChoice(Owner), "an update that has sharing choices");
        }

        // A Flutter profile from before this version: overlay saved, device data, never asked (D563 tells this one once).
        using var flutter = new Root();
        SaveOverlay(flutter.Path);
        File.WriteAllText(System.IO.Path.Combine(flutter.Path, "application-preferences.v1.json"), "synthetic");
        _ = new FirstUseStartupReader(flutter.Path, () => new("update", "0.8.0"));
        var unasked = new LocalPrivacyStore(flutter.Path);
        using var publisher = Publisher(unasked, () => { });
        await SignIn(unasked, publisher);
        Check(unasked.HasPublicationConsent(Owner), "D563: an earlier version, never asked, is switched on once");
    }

    // What versions up to 0.7.5.1 leave behind, each alone, then an ordinary update and an overlay change before signing in.
    internal static Task UpgradesAreNotNew()
    {
        foreach (var file in new[] { "application-preferences.v1.json", "application-behavior.json", "local-event-log.json",
            "overlay.settings", "overlay.layout", "overlay.presets", "notification.settings.json", "sync-privacy.settings.json",
            "local-play-session.json" })
            Upgrade(file, root => File.WriteAllText(System.IO.Path.Combine(root, file), "synthetic"), "previousUse");
        foreach (var directory in new[] { "game-log-local-v1", "gameplay-time-local-v1", "personal-profile-cache", "chat-history", "overlay-v2" })
            Upgrade(directory, root => Directory.CreateDirectory(System.IO.Path.Combine(root, directory)), "previousUse");
        // These do not decide the guide, but somebody has used the program.
        foreach (var directory in new[] { "first-use-mode-v1", "guide-state-v1", "hangar-local-v1", "local-contract-history-v1", "shared-events-v1" })
            Upgrade(directory, root => Directory.CreateDirectory(System.IO.Path.Combine(root, directory)), "updateInstallation");
        Upgrade("notification settings", root => File.WriteAllText(System.IO.Path.Combine(root, "notification-settings.v1.json"), "synthetic"),
            "updateInstallation");
        // The data was moved: nothing is where the program looks now.
        Check(HostDataRoot.IsIsolatedTestProcess, "never the real folder");
        Directory.CreateDirectory(HostDataRoot.BootstrapDirectory);
        var locator = System.IO.Path.Combine(HostDataRoot.BootstrapDirectory, StorageRootLocator.FileName);
        Check(!File.Exists(locator), "the test folder starts without a locator");
        File.WriteAllText(locator, "synthetic");
        try { Upgrade("moved data", _ => { }, "updateInstallation"); }
        finally { File.Delete(locator); }
        // Not readable is not the same as nothing there.
        Upgrade("unreadable history", root => Directory.CreateDirectory(System.IO.Path.Combine(root, "local-event-log.json")), "unreadableHistory");
        Upgrade("unreadable progress", root =>
        {
            Directory.CreateDirectory(System.IO.Path.Combine(root, "local-first-use-v1"));
            File.WriteAllBytes(System.IO.Path.Combine(root, "local-first-use-v1", "state.bin"), [1, 2, 3]);
        }, "unreadableProgress");
        return Task.CompletedTask;
    }

    private static void Upgrade(string name, Action<string> seed, string reason)
    {
        using var root = new Root();
        seed(root.Path);
        var first = Start(root.Path, "update").Read();
        Check(first.Eligibility != "firstUse" && first.Reason == reason, name + ": guide " + first);
        SaveOverlay(root.Path);
        Start(root.Path, "update");
        Check(!new LocalPrivacyStore(root.Path).NeedsFirstChoice(Owner), name + ": an upgrade is not asked");
    }

    // Asking about sharing and showing the setup guide are two decisions; only the first one changed.
    internal static Task GuideIsUnchanged()
    {
        using var twice = new Root();
        Check(Start(twice.Path, "update").Read() == new FirstUseStartupObservation("returning", "updateInstallation", false),
            "installed twice: no guide, as before");
        SaveOverlay(twice.Path);
        Check(Start(twice.Path, "update").Read() == new FirstUseStartupObservation("returning", "previousUse", false),
            "installed twice, second start: no guide, as before");
        using var fresh = new Root();
        Check(Start(fresh.Path, "fresh").Read() == new FirstUseStartupObservation("firstUse", "freshInstallation", false), "new: guide");
        Check(Start(fresh.Path, "update").Read().Eligibility == "firstUse", "new, then updated: guide");
        return Task.CompletedTask;
    }

    // Also whoever was switched on without being asked: the choice on this computer stays as it is.
    internal static async Task SharingAlreadyOnStaysOn()
    {
        foreach (var overlay in new[] { false, true })
        {
            using var root = new Root();
            _ = new FirstUseStartupReader(root.Path, () => new("fresh", "0.8.0"));
            if (overlay) SaveOverlay(root.Path);
            var before = new LocalPrivacyStore(root.Path);
            before.Save(Owner, 0, Guid.NewGuid().ToString("N"), new(true, new(PlayerSharedStateFields.Presence, true, false, []),
                new(PlayerSharedStateFields.None, false), []), () => true);
            before.SetPublicationConsent(Owner, 1, true, () => true);
            var saved = before.ReadPublicationMetadata(Owner);

            _ = new FirstUseStartupReader(root.Path, () => new("update", "0.8.1"));
            var store = new LocalPrivacyStore(root.Path);
            var sends = 0;
            using var publisher = Publisher(store, () => Interlocked.Increment(ref sends));
            Check(publisher.StatusFor(Owner).FirstUseRequired == false, "not asked again");
            await publisher.ApplyAsync(Owner, 1, store.Read(Owner).Revision, default);
            Check(sends >= 1 && store.ReadPublicationMetadata(Owner) == saved, "sharing goes on unchanged");
        }
    }

    // What the client does on its own after a sign-in (unasked_sharing_consent_flow.dart): whoever need not be asked and has
    // never been asked gets the defaults saved and switched on.
    private static async Task SignIn(LocalPrivacyStore store, PrivacyPublication publisher)
    {
        var status = publisher.StatusFor(Owner);
        if (status.FirstUseRequired != false || status.ConsentUnasked != true) return;
        store.Save(Owner, store.Read(Owner).Revision, Guid.NewGuid().ToString("N"), LocalPrivacySettings.EditorDefaults, () => true);
        await publisher.ApplyAsync(Owner, 1, store.Read(Owner).Revision, default, grantUnasked: true);
    }

    // A server nothing may reach.
    internal class Untouched : DispatchProxy
    {
        internal int Calls;
        protected override object? Invoke(MethodInfo? method, object?[]? arguments)
        {
            Interlocked.Increment(ref Calls);
            throw new AccountBridgeHostException("test.unreachable");
        }
    }

    private static FirstUseStartupReader Start(string root, string kind) =>
        new(root, () => new(kind, "0.8.0"));

    private static void SaveOverlay(string root)
    {
        var overlay = new OverlayWorkspaceStore(root, enableSourcePresets: true, overlayFolder: OverlayWorkspaceStore.V2Folder);
        var state = overlay.Load();
        overlay.Apply(new(state.Revision, OverlayWorkspaceMutationKind.SaveActive,
            Settings: state.Settings with { ShowChat = !state.Settings.ShowChat }, Layout: state.Layout,
            RenderMode: state.RenderMode, Hotkey: state.Hotkey));
        Check(File.Exists(System.IO.Path.Combine(root, "desktop.config")), "saving the overlay writes desktop.config");
    }

    private static PrivacyPublication Publisher(LocalPrivacyStore store, Action sent)
    {
        var input = new PrivacyPublicationInput(Owner, 1, "Synthetic", true, "LIVE",
            new(new("connected", "US", "synthetic"), new("confirmed", "Test"), new("confirmed", "Test", "Test")),
            AppPresenceConfirmed: true);
        return new(store, () => input, (_, _, _) => { sent(); return Task.CompletedTask; }, startTimer: false,
            visibility: () => PlayerPresenceVisibilityMode.Online);
    }

    private static Task FleetDefault(LocalPrivacyStore store, Action read)
    {
        return new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L), (_, _, _) =>
        {
            read();
            return Task.FromResult(new OfficialRealtimeContextWire(4, "officialFleet:7", Target, null, "initial", true));
        }, () => true, canDefault: (owner, _) => store.HasPublicationConsent(owner)).InitializeDefaultAsync((_, _) => "officialFleet:7", default);
    }

    private sealed class Root : IDisposable
    {
        internal string Path { get; } = Directory.CreateTempSubdirectory("sb-asks-first-").FullName;
        public void Dispose()
        {
            try { Directory.Delete(Path, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }

    private static void Check(bool value, string label)
    {
        if (!value) throw new InvalidOperationException(label);
    }
}
