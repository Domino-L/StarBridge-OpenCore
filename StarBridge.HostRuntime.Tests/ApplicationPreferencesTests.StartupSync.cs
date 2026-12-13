using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class ApplicationPreferencesTests
{
    internal static async Task StartupSyncFailureStillReadsSavedPreferences()
    {
        using var fixture = new FailedStartupSyncFixture();
        var read = await fixture.Dispatcher.DispatchAsync(Request("startup-sync-read", 3));

        AssertEqual(BridgeResponseStatuses.Ok, read.Response.Status, "failed sync still reads");
        AssertEqual(fixture.Saved.Revision, read.Response.Payload.GetProperty("revision").GetInt64(), "saved revision");
        AssertEqual(ApplicationPreferencesStorageStates.Ready,
            read.Response.Payload.GetProperty("storageState").GetString(), "saved storage state");
        var preferences = read.Response.Payload.GetProperty("preferences");
        AssertEqual(fixture.Saved.LocaleOverride, preferences.GetProperty("localeOverride").GetString(), "saved locale");
        var behavior = preferences.GetProperty("applicationBehavior");
        AssertEqual(true, behavior.GetProperty("launchAtStartup").GetBoolean(), "saved startup value");
        AssertEqual(true, behavior.GetProperty("startupChoiceMade").GetBoolean(), "saved startup choice");
        AssertEqual(fixture.Saved, fixture.Store.Load().Snapshot, "read does not change saved preferences");
    }

    internal static async Task StartupSyncFailureStillSavesLanguage()
    {
        using var fixture = new FailedStartupSyncFixture();
        // Start with a write: Current() must also tolerate the failed initial sync here.
        var write = await fixture.Dispatcher.DispatchAsync(Request("startup-sync-language", 3,
            ApplicationPreferencesRequestNames.Update,
            new { schemaVersion = 1, expectedRevision = fixture.Saved.Revision, patch = new { localeOverride = "zh-TW" } }));

        AssertEqual(BridgeResponseStatuses.Ok, write.Response.Status, "language save after failed sync");
        AssertEqual("zh-TW", write.Response.Payload.GetProperty("preferences").GetProperty("localeOverride").GetString(), "saved language response");
        AssertEqual(fixture.Saved with { Revision = fixture.Saved.Revision + 1, LocaleOverride = "zh-TW" },
            new ApplicationPreferencesStore(fixture.Root).Load().Snapshot, "language updated on disk, other values retained");
        AssertEqual(1, fixture.Registration.SyncCalls, "language write does not retry startup sync");
        AssertEqual(0, fixture.Registration.SaveCalls, "language write does not update startup registration");
    }

    internal static async Task StartupSyncFailureStillRejectsExplicitStartupChange()
    {
        using var fixture = new FailedStartupSyncFixture();
        var preferencesPath = Path.Combine(fixture.Root, "application-preferences.v1.json");
        var originalJson = File.ReadAllText(preferencesPath);
        var write = await fixture.Dispatcher.DispatchAsync(Request("startup-sync-explicit-change", 3,
            ApplicationPreferencesRequestNames.Update,
            new
            {
                schemaVersion = 1, expectedRevision = fixture.Saved.Revision,
                patch = new
                {
                    applicationBehavior = new
                    {
                        launchAtStartup = false, keepRunningInBackground = true,
                        startMinimized = false, startupChoiceMade = true,
                        closeBehaviorChoiceMade = false, backgroundHintShown = false
                    }
                }
            }));

        AssertEqual(BridgeResponseStatuses.Error, write.Response.Status, "explicit startup change rejected");
        AssertEqual(ApplicationPreferencesStableErrors.StartupRegistrationFailed, write.Response.Error?.Code, "startup failure code");
        AssertEqual(true, write.Response.Error?.Retryable, "startup failure remains retryable");
        AssertEqual(1, fixture.Registration.SaveCalls, "explicit change reaches startup transaction");
        AssertEqual(originalJson, File.ReadAllText(preferencesPath), "failed startup transaction leaves file unchanged");
        AssertEqual(fixture.Saved, fixture.Store.Load().Snapshot, "failed startup transaction preserves snapshot");
        var read = await fixture.Dispatcher.DispatchAsync(Request("startup-sync-after-rejection", 3));
        AssertEqual(BridgeResponseStatuses.Ok, read.Response.Status, "read after rejected startup change");
        AssertEqual(fixture.Saved.Revision, read.Response.Payload.GetProperty("revision").GetInt64(), "cached revision unchanged");
        AssertEqual(true, read.Response.Payload.GetProperty("preferences").GetProperty("applicationBehavior")
            .GetProperty("launchAtStartup").GetBoolean(), "cached startup value unchanged");
    }

    internal static async Task StartupSyncFailureIsAttemptedOnlyOnce()
    {
        using var fixture = new FailedStartupSyncFixture();
        var first = await fixture.Dispatcher.DispatchAsync(Request("startup-sync-first", 3));
        var second = await fixture.Dispatcher.DispatchAsync(Request("startup-sync-second", 3));

        AssertEqual(1, fixture.Registration.SyncCalls, "two reads attempt startup sync once");
        AssertEqual(BridgeResponseStatuses.Ok, first.Response.Status, "first read succeeds");
        AssertEqual(BridgeResponseStatuses.Ok, second.Response.Status, "second read succeeds");
        AssertEqual(first.Response.Payload.GetRawText(), second.Response.Payload.GetRawText(), "cached saved preferences returned");
    }

    private sealed class FailedStartupSyncFixture : IDisposable
    {
        internal string Root { get; } = Path.Combine(Directory.GetCurrentDirectory(), "_cxbuild", "startup-sync", Guid.NewGuid().ToString("N"));
        internal ApplicationPreferencesSnapshot Saved { get; } = ApplicationPreferencesSnapshot.Default with
        {
            Revision = 7, LocaleOverride = "en-US", LaunchAtStartup = true, StartupChoiceMade = true
        };
        internal ApplicationPreferencesStore Store { get; }
        internal FailingStartupSyncRegistration Registration { get; } = new();
        internal ApplicationPreferencesBridgeDispatcher Dispatcher { get; }

        internal FailedStartupSyncFixture()
        {
            Store = new ApplicationPreferencesStore(Root);
            Store.Save(Saved);
            Dispatcher = new ApplicationPreferencesBridgeDispatcher(Store, Registration, () => 3);
        }

        public void Dispose()
        {
            Dispatcher.Dispose();
            Directory.Delete(Root, recursive: true);
        }
    }

    private sealed class FailingStartupSyncRegistration : IApplicationStartupRegistration
    {
        internal int SyncCalls { get; private set; }
        internal int SaveCalls { get; private set; }

        public bool TrySetEnabled(bool enabled, out string? error)
        {
            SyncCalls++;
            error = nameof(IOException);
            return false;
        }

        public bool TrySave(bool enabled, bool previous, Action save, out string? error)
        {
            SaveCalls++;
            error = nameof(UnauthorizedAccessException);
            return false;
        }
    }
}
