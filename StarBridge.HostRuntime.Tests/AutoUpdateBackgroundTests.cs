using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Win32.SafeHandles;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

internal static class AutoUpdateBackgroundTests
{
    private const string Platform = "windows-x64";
    private const string Version = "0.7.5";
    private const string Query = "query-canary";
    private const string PackageUrl = "https://jp.example.invalid/setup.exe?p=" + Query;
    private static readonly FlutterUpdateMirror Japan = new("jp", "https://jp.example.invalid/v3.json?p=" + Query);
    private static readonly FlutterUpdateMirror HongKong = new("hk", "https://hk.example.invalid/v3.json?p=" + Query);
    private static readonly DateTimeOffset Now = new(2026, 11, 25, 12, 0, 0, TimeSpan.Zero);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
        { DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull };

    internal static async Task Verify()
    {
        await DisabledStartupCheckAsync();
        RenameFiles();
        await ConcurrentMetadataPublishAsync();
        await OtherFilesKeepSavingAsync();
        FoldersStayPut();
        await ResumeAsync("206");
        await ResumeAsync("206", shortRoot: true);
        await ResumeAsync("206", extendedRoot: true);
        await RejectExtendedUncRootAsync();
        await ResumeAsync("200");
        await ResumeAsync("416");
        await ResumeAsync("bad-total");
        await FailuresAsync(badHash: true);
        await FailuresAsync(badHash: false);
        await RejectWhileReaderContendsAsync();
        await RejectInvalidPackagesAsync();
        await PublishSharingAsync();
        await OccupiedFinalNameAsync();
        await FinalNameCollisionAtRenameAsync();
        await LockedPartialUsesStagingAsync();
        await GamePauseAsync();
        await ConcurrentHardLinkAsync();
        await BlockNewRequestsAsync();
        await StopOnBrakeAsync();
        await DecisionsAsync();
        await ReplayAndFallbackAsync();
        await PreferencesAsync();
        await DisabledStillReportsAsync();
        await ManualFollowsPauseAndBlockAsync();
        await ReplaceMetadataAsync();
        await ReplaceInvalidInstallIdentityAfterFallbackAsync();
        await RejectLinkedMetadataAsync();
        await StorageAsync();
        await CurrentCaseAliasAsync();
        await UnsafeCurrentStorageAsync();
        Console.WriteLine("SUMMARY AUTOUPDATE passed=1 failed=0");
    }

    internal static async Task DisabledStartupCheckAsync()
    {
        var enabled = false;
        var requests = 0;
        var bridge = new FlutterUpdateBridgeDispatcher(
            new FlutterInstallerUpdateSource(new Uri("https://offline.invalid/v1"), Platform, "0.7.4", new Dictionary<string, string>(),
                new FakeHandler((_, _) => { requests++; return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound)); })),
            () => "0.7.4", () => 0) { ReadAutomaticEnabled = () => enabled };
        var automatic = BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.RequestName, "disabled-startup", 0,
            new { schemaVersion = 1, automatic = true });
        var result = await bridge.DispatchAsync(automatic);
        Require(result.Response.Payload.GetProperty("state").GetString() == "auto-disabled" && requests == 0,
            "Disabled automatic startup check sent a request");
        var manual = BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.RequestName, "manual-startup", 0, new { schemaVersion = 1 });
        Require((await bridge.DispatchAsync(manual)).Response.Status == "ok" && requests == 1,
            "Disabling automatic checks suppressed a manual request");
        enabled = true;
        Require((await bridge.DispatchAsync(automatic)).Response.Status == "ok" && requests == 2,
            "Enabled automatic check did not use the source");
        enabled = false;
        await bridge.DispatchAsync(automatic);
        Require(requests == 2, "Turning automatic checks off again sent a request");
        bridge.Dispose();
    }

    // Settings sit directly in the data folder and are replaced by renaming, by us and by other programs
    // next to it. Neither side may turn the other away.
    private static async Task OtherFilesKeepSavingAsync()
    {
        await using var fixture = new Fixture();
        var inner = Path.Combine(fixture.Root, "data");
        var store = new AutoUpdateStore(inner);
        store.UpdateState(state => state);
        var refused = new System.Collections.Concurrent.ConcurrentQueue<string>();
        using var stop = new CancellationTokenSource();
        var updates = 0;
        var running = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var update = Task.Run(() =>
        {
            for (; !stop.IsCancellationRequested; updates++)
            {
                try { if (updates % 8 == 0) store.UpdateState(state => state); else store.ValidateDirectories(); }
                catch (IOException error) { refused.Enqueue($"update 0x{error.HResult:X8}"); }
                running.TrySetResult();
            }
        });
        await WithTimeout(running.Task);
        foreach (var folder in new[] { inner, fixture.Root })
        {
            var settings = Path.Combine(folder, "settings.json");
            for (var i = 0; i < 400; i++)
            {
                File.WriteAllText(settings + ".tmp", "saved " + i);
                try { File.Move(settings + ".tmp", settings, overwrite: true); }
                catch (IOException error) { refused.Enqueue($"settings 0x{error.HResult:X8}"); }
            }
        }
        stop.Cancel();
        await update;
        Require(updates > 0 && refused.IsEmpty, $"saving next to an update check: {refused.Count} refused, first {refused.FirstOrDefault()}");
    }

    // Sharing the folders for writing must not let one be moved away, deleted or turned into a link meanwhile.
    private static void FoldersStayPut()
    {
        var top = Directory.CreateTempSubdirectory("starbridge-update-folders-").FullName;
        var elsewhere = Directory.CreateTempSubdirectory("starbridge-update-elsewhere-").FullName;
        try
        {
            var parent = Path.Combine(top, "parent");
            var data = Path.Combine(parent, "data");
            var updates = Path.Combine(data, "auto-update");
            lock (AutoUpdateDirectoryChain.Gate)
            {
                using var chain = AutoUpdateDirectoryChain.Open(data, create: true)!;
                foreach (var folder in new[] { parent, data, updates, Path.Combine(updates, "downloads") })
                {
                    Require(Refused(() => Directory.Move(folder, folder + "-moved")), "a folder in use can not be renamed: " + folder);
                    Require(Refused(() => Directory.Delete(folder)), "a folder in use can not be deleted: " + folder);
                    var linked = false;
                    _ = Refused(() => linked = TryJunction(folder, elsewhere)); // Its cleanup is refused as well.
                    Require(!linked && IsPlain(folder), "a folder in use can not become a link: " + folder);
                }
                Require(Refused(() =>
                {
                    File.WriteAllText(Path.Combine(updates, "a.tmp"), "a");
                    File.Move(Path.Combine(updates, "a.tmp"), Path.Combine(updates, "a.json"));
                }), "the update folder itself stays closed to others");
            }

            // The first start: the data folder is still empty, so nothing inside it holds it in place yet.
            var fresh = Path.Combine(top, "fresh");
            Directory.CreateDirectory(fresh);
            var handles = new List<SafeFileHandle> { AutoUpdateFiles.OpenDrive(char.ToUpperInvariant(fresh[0]) + ":\\") };
            try
            {
                foreach (var part in fresh[3..].Split('\\'))
                    handles.Add(AutoUpdateFiles.OpenRelative(handles[^1], part, AutoUpdateFiles.ReadData,
                        FileShare.ReadWrite, AutoUpdateFiles.OpenExisting, directory: true)!);
                Require(TryJunction(fresh, elsewhere), "the fixture turns the empty folder into a link");
                var stopped = false;
                try
                {
                    handles.Add(AutoUpdateFiles.OpenRelative(handles[^1], "auto-update", AutoUpdateFiles.ReadData,
                        FileShare.Read, AutoUpdateFiles.OpenIf, directory: true)!);
                    AutoUpdateFiles.CheckDirectory(handles[^1], Path.Combine(fresh, "auto-update"));
                }
                catch (Exception error) when (error is IOException or InvalidDataException)
                { stopped = true; }
                Require(stopped, "a link made after the folder was opened is noticed");
                Require(Directory.GetFileSystemEntries(elsewhere).Length == 0, "nothing is created behind the link");
            }
            finally
            {
                foreach (var handle in handles) handle.Dispose();
                if (!IsPlain(fresh)) Directory.Delete(fresh);
            }
        }
        finally
        {
            Directory.Delete(top, recursive: true);
            Directory.Delete(elsewhere, recursive: true);
        }

        static bool IsPlain(string folder) => (File.GetAttributes(folder) & FileAttributes.ReparsePoint) == 0;
        static bool Refused(Action action)
        {
            try { action(); return false; }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return true; }
        }
    }

    private static async Task ConcurrentMetadataPublishAsync()
    {
        await using var fixture = new Fixture();
        var downloads = fixture.Store.OpenDirectories().Downloads;
        var final = fixture.Sha + ".exe";
        using var start = new Barrier(2);

        // A missing notice still replaces state.json while the transfer checks the
        // final name. Exercise both directions of the Windows parent-directory race.
        var notice = Task.Run(() =>
        {
            Require(start.SignalAndWait(TimeSpan.FromSeconds(10)), "notice writer started");
            for (var i = 0; i < 32; i++)
                fixture.Store.UpdateState(s => s with { NoticeVersion = null, EndOfServiceAt = null });
        });
        var transfer = Task.Run(() =>
        {
            Require(start.SignalAndWait(TimeSpan.FromSeconds(10)), "download checker started");
            for (var i = 0; i < 512; i++)
            {
                using var occupied = downloads.Open(final, share: FileShare.None);
                Require(occupied is null, "metadata publish does not create a package");
            }
        });
        await Task.WhenAll(notice, transfer);
    }

    private static async Task ResumeAsync(string mode, bool shortRoot = false, bool extendedRoot = false)
    {
        await using var fixture = new Fixture(shortRoot: shortRoot, extendedRoot: extendedRoot);
        if (shortRoot && !fixture.UsesShortRoot) return;
        var partial = fixture.PackagePath(".partial");
        File.WriteAllBytes(partial, fixture.Package[..3]);
        var stale = Path.Combine(Path.GetDirectoryName(partial)!, new string('e', 64) + ".exe");
        if (shortRoot) File.WriteAllText(stale, "stale");
        var starts = new List<long?>();
        fixture.Download = (request, _) =>
        {
            var start = Start(request);
            starts.Add(start);
            return Task.FromResult((mode, start) switch
            {
                ("206", 3) => Partial(fixture.Package, 3),
                ("416", 3) => new HttpResponseMessage(HttpStatusCode.RequestedRangeNotSatisfiable),
                ("bad-total", 3) => Partial(fixture.Package, 3, fixture.Package.Length + 1),
                _ => Ok(fixture.Package)
            });
        };
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "ready", mode + " produces ready" + fixture.FailureDetails());
        Require(starts.SequenceEqual(mode is "416" or "bad-total" ? new long?[] { 3, null } : [3]),
            mode + " uses expected ranges");
        Require(!File.Exists(partial) && File.ReadAllBytes(fixture.PackagePath(".exe")).SequenceEqual(fixture.Package),
            mode + " promotes verified bytes");
        if (shortRoot) Require(!File.Exists(stale), "short root removes an old package");
        Require(fixture.Store.ReadReady() is { Version: Version, Bytes: 12, PreparedAt: var at } ready &&
            at == Now && Convert.FromBase64String(ready.ManifestBase64).SequenceEqual(fixture.Manifest!),
            "ready retains exact signed manifest and metadata");
        var requests = starts.Count;
        await fixture.CheckAndWait();
        Require(starts.Count == requests && fixture.Scheduler.Snapshot.State == "ready", "verified SHA is reused");
        if (mode == "200")
        {
            File.Delete(fixture.PackagePath(".exe"));
            File.WriteAllBytes(partial, fixture.Package[..3]);
            await fixture.CheckAndWait();
            Require(starts.Count == requests + 1 && starts[^1] is null && fixture.Scheduler.Snapshot.State == "ready",
                "a mirror ignoring Range is remembered for the session");
        }
    }

    private static void RenameFiles()
    {
        var temp = Directory.CreateTempSubdirectory("sb-rename-");
        try
        {
            var directories = AutoUpdateDirectories.Open(temp.FullName, create: true, includeDownloads: false)!;
            var directory = directories.Root;
            const string sourceName = "source.tmp", movedName = "moved.tmp", targetName = "target.tmp";
            const string content = "source content";
            var sourcePath = Path.Combine(directory.Path, sourceName);
            var movedPath = Path.Combine(directory.Path, movedName);
            var targetPath = Path.Combine(directory.Path, targetName);

            File.WriteAllText(sourcePath, content);
            directory.Move(sourceName, movedName, overwrite: false);
            Require(!File.Exists(sourcePath) && File.Exists(movedPath) && File.ReadAllText(movedPath) == content,
                "rename without replacement moves the file and preserves its content");

            File.WriteAllText(targetPath, "old target content");
            directory.Move(movedName, targetName, overwrite: true);
            Require(!File.Exists(movedPath) && File.Exists(targetPath) && File.ReadAllText(targetPath) == content,
                "rename with replacement moves the file and preserves its content");
        }
        finally { temp.Delete(recursive: true); }
    }

    private static async Task RejectExtendedUncRootAsync()
    {
        await using var fixture = new Fixture();
        await using var scheduler = fixture.CreateScheduler(@"\\?\UNC\updates.example.invalid\share\profile");
        await WithTimeout(scheduler.CheckOnceAsync());
        Require(scheduler.Snapshot.State == "failed" && fixture.ManifestRequests == 0 &&
            fixture.DownloadRequests == 0 &&
            fixture.Diagnostics.Any(item => item.Contains("reason=unsafe-auto-update-directory", StringComparison.Ordinal)),
            "extended UNC is rejected before any request with a fixed diagnostic");
    }

    private static async Task PublishSharingAsync()
    {
        foreach (var reject in new[] { false, true })
        foreach (var replace in new[] { false, true })
        {
            await using var fixture = new Fixture();
            var partial = fixture.PackagePath(".partial");
            var final = fixture.PackagePath(".exe");
            var contested = reject ? final : partial;
            File.WriteAllBytes(partial, fixture.Package[..3]);
            FileStream? reader = null;
            var retried = false;
            var sent = 0;
            using var http = new HttpClient(new FakeHandler((request, _) =>
            {
                sent++;
                Require(Start(request) == 3, "contended download resumes from the partial");
                return Task.FromResult(Ok(fixture.Package));
            }));
            var downloader = new AutoUpdateDownloader(fixture.Store, http, (path, _, _) =>
            {
                if (!reject) return Task.CompletedTask;
                reader = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read);
                throw new InvalidDataException();
            }, detail =>
            {
                // Release only after a real sharing violation. No timing or polling dependency.
                var step = reject ? "discard-package" : "publish";
                if (!detail.StartsWith($"step={step} retry=sharing ", StringComparison.Ordinal) ||
                    !detail.Contains("code=80070020", StringComparison.Ordinal) || reader is null) return;
                reader.Dispose();
                reader = null;
                retried = true;
                if (!replace) return;
                File.Move(contested, contested + ".saved");
                File.WriteAllBytes(contested, fixture.Package); // Same bytes, different file ID.
            }, beforePublishRename: () =>
            {
                if (!reject) reader = File.Open(partial, FileMode.Open, FileAccess.Read, FileShare.Read);
            });

            try
            {
                using var package = await downloader.PrepareAsync(fixture.Release, null, () => long.MaxValue, _ => { }, default);
                Require(!reject && !replace && package.Name == fixture.Sha + ".exe" &&
                    File.ReadAllBytes(final).SequenceEqual(fixture.Package), "only the original verified package is published");
            }
            catch (InvalidDataException error) when (reject || replace)
            {
                var expected = (reject, replace) switch
                {
                    (false, true) => "auto-update-package-object-changed",
                    (true, true) => "auto-update-completed-unavailable",
                    _ => "auto-download-mirrors-exhausted"
                };
                Require(error.Message == expected, "publisher rejection and file substitution fail closed");
            }
            finally { reader?.Dispose(); }
            Require(retried && sent == 1, "sharing retry does not redownload");
            if (replace)
                Require(File.Exists(contested + ".saved") && File.ReadAllBytes(contested).SequenceEqual(fixture.Package) &&
                    !File.Exists(reject ? partial : final),
                    "retry leaves a replacement file untouched");
            else
                Require(!File.Exists(partial) && File.Exists(final) == !reject,
                    "retry publishes the approved installer and removes a rejected one");
        }
    }

    private static async Task OccupiedFinalNameAsync()
    {
        await using var fixture = new Fixture(twoMirrors: true);
        SetPackageMirrors(fixture);
        var path = fixture.PackagePath(".exe");
        var invalid = new byte[fixture.Package.Length];
        File.WriteAllBytes(path, invalid);
        using (var held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
        {
            await fixture.CheckAndWait();
            Require(fixture.Scheduler.Snapshot.State == "failed" && fixture.DownloadRequests == 0 &&
                File.ReadAllBytes(path).SequenceEqual(invalid) && fixture.Store.ReadReady() is null,
                "an undeletable invalid final package blocks both mirrors");
        }
        File.Delete(path);
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "failed" && fixture.DownloadRequests == 0,
            "unavailable final package stays disabled for the session");
    }

    private static async Task FinalNameCollisionAtRenameAsync()
    {
        await using var fixture = new Fixture();
        var release = fixture.Release with
        {
            DownloadUrls = [new("jp", PackageUrl), new("hk", "https://hk.example.invalid/setup.exe")]
        };
        var path = fixture.PackagePath(".exe");
        var sent = 0;
        var injected = false;
        var observed = false;
        using var http = new HttpClient(new FakeHandler((_, _) =>
        {
            sent++;
            return Task.FromResult(Ok(fixture.Package));
        }));
        var downloader = new AutoUpdateDownloader(fixture.Store, http, (_, _, _) => Task.CompletedTask, detail =>
        {
            if (!detail.Contains("reason=auto-update-rename", StringComparison.Ordinal)) return;
            Require(File.ReadAllText(path) == "occupied", "publish never replaces the competing final name");
            File.Delete(path);
            observed = true;
        }, beforePublishRename: () =>
        {
            if (injected) return;
            injected = true;
            File.WriteAllText(path, "occupied");
        });

        try
        {
            using var package = await downloader.PrepareAsync(release, null, () => long.MaxValue, _ => { }, default);
            Require(false, "a publish collision must abort preparation");
        }
        catch (IOException error) when (error.Message == "auto-update-rename") { }
        Require(observed && sent == 1 && !File.Exists(path), "rename collision stops the remaining mirrors");

        try
        {
            using var package = await downloader.PrepareAsync(release, null, () => long.MaxValue, _ => { }, default);
            Require(false, "a publish collision must disable the candidate for this session");
        }
        catch (InvalidDataException error) when (error.Message == "auto-update-completed-unavailable") { }
        Require(sent == 1, "no package request after the competing final name disappears");
    }

    private static async Task LockedPartialUsesStagingAsync()
    {
        await using var fixture = new Fixture(twoMirrors: true);
        SetPackageMirrors(fixture);
        var partial = fixture.PackagePath(".partial");
        var directory = Path.GetDirectoryName(partial)!;
        var stale = Path.Combine(directory, fixture.Sha + ".1234abcd.partial");
        var unrelated = Path.Combine(directory, fixture.Sha + ".1234ABC0.partial");
        File.WriteAllBytes(partial, fixture.Package[..3]);
        File.WriteAllText(stale, "stale");
        File.WriteAllText(unrelated, "keep");
        var staging = new List<string>();
        using var held = new FileStream(partial, FileMode.Open, FileAccess.Read, FileShare.Read);
        fixture.Download = (request, _) =>
        {
            var name = Directory.EnumerateFiles(directory).Select(Path.GetFileName)
                .Single(name => name is not null && AutoUpdateStore.IsStagingPackageName(name))!;
            staging.Add(name);
            Require(Start(request) is null, "a new staging package starts at zero");
            return Task.FromResult(staging.Count == 1
                ? new HttpResponseMessage(HttpStatusCode.ServiceUnavailable) : Ok(fixture.Package));
        };
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "ready" && fixture.DownloadRequests == 2 &&
            staging.Distinct().Count() == 2 && staging.All(name => !File.Exists(Path.Combine(directory, name))) &&
            File.ReadAllBytes(partial).SequenceEqual(fixture.Package[..3]) && !File.Exists(stale) &&
            File.ReadAllText(unrelated) == "keep", "locked partial stays intact while mirrors use fresh staging names");
    }

    private static void SetPackageMirrors(Fixture fixture)
    {
        var release = fixture.Release with
        {
            DownloadUrls = [new("jp", PackageUrl), new("hk", "https://hk.example.invalid/setup.exe")]
        };
        fixture.JapanManifest = fixture.Manifest = fixture.SignedV3(release, Now);
    }

    private static async Task RejectWhileReaderContendsAsync()
    {
        await using var fixture = new Fixture();
        var partial = fixture.PackagePath(".partial");
        var completed = fixture.PackagePath(".exe");
        using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var firstOpen = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        Task? reader = null;
        fixture.Download = async (_, _) =>
        {
            // A scanner tries to open the partial as soon as the exclusive writer lets go.
            reader = Task.Factory.StartNew(() =>
            {
                while (!stop.IsCancellationRequested)
                {
                    using var handle = CreateFileW(partial, 0x80000000, FileShare.Read, IntPtr.Zero, 3, 0, IntPtr.Zero);
                    var error = handle.IsInvalid ? Marshal.GetLastWin32Error() : 0;
                    firstOpen.TrySetResult(error);
                    if (!handle.IsInvalid) { stop.Token.WaitHandle.WaitOne(); return; }
                    if (error != 32) return;
                }
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
            await WithTimeout(firstOpen.Task);
            return Ok(new byte[fixture.Package.Length]);
        };
        bool? cleanAtFailure = null;
        fixture.Scheduler.Changed += snapshot =>
        {
            if (snapshot.State == "failed")
                cleanAtFailure = !File.Exists(partial) && !File.Exists(completed) && fixture.Store.ReadReady() is null;
        };
        try { await fixture.CheckAndWait(); }
        finally
        {
            stop.Cancel();
            if (reader is not null) await WithTimeout(reader);
        }
        Require(firstOpen.Task.IsCompletedSuccessfully && await firstOpen.Task == 32 &&
            fixture.Diagnostics.Any(d => d.Contains("reason=auto-download-hash-mismatch", StringComparison.Ordinal)),
            "reader encounters a sharing violation before hash validation fails");
        Require(cleanAtFailure == true && !File.Exists(partial),
            "failed validation removes candidate files before publishing failure despite a competing reader");
    }

    private static async Task FailuresAsync(bool badHash)
    {
        await using var fixture = new Fixture();
        fixture.Download = (_, _) => Task.FromResult(Ok(badHash
            ? new byte[fixture.Package.Length] : fixture.Package[..3]));
        for (var count = 1; count <= 3; count++)
        {
            await fixture.CheckAndWait();
            Require(fixture.Scheduler.Snapshot.State == "failed" &&
                fixture.Store.ReadState().Failures.GetValueOrDefault(Version) == count, "failure increments once per round");
            Require(!File.Exists(fixture.PackagePath(".partial")) && !File.Exists(fixture.PackagePath(".exe")) &&
                fixture.Store.ReadReady() is null, "failed validation removes candidate files" + fixture.FailureDetails());
        }
        await fixture.CheckAndWait();
        Require(fixture.DownloadRequests == 3, "fourth attempt is suppressed");
        fixture.Download = (_, _) => throw new HttpRequestException(PackageUrl);
        await fixture.RestartAsync();
        Require(fixture.Store.ReadState().Failures.Count == 0, "next start clears failures");
        var installId = AutoUpdateInstallIdentity.ReadOrCreate(fixture.Root);
        await fixture.CheckAndWait();
        Require(fixture.DownloadRequests == 4 && fixture.Diagnostics.Any(detail => detail.Contains("download", StringComparison.Ordinal)),
            "new session retries and logs a safe reason");
        Require(fixture.Diagnostics.All(detail => !detail.Contains(Query, StringComparison.Ordinal) &&
            !detail.Contains(installId, StringComparison.Ordinal)), "diagnostics omit install ID and URL query");
    }

    private static async Task GamePauseAsync()
    {
        await using var fixture = new Fixture { Game = true };
        await fixture.CheckAndWait();
        Require(fixture.ManifestRequests == 0 && fixture.DownloadRequests == 0 &&
            fixture.Scheduler.Snapshot.State == "pausedForGame", "game defers the scheduled check");
        fixture.Game = false;
        var body = new PausingBody(fixture.Package[..3]);
        fixture.Download = (request, _) => Task.FromResult(Start(request) switch
        {
            null => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(body) },
            3 => Partial(fixture.Package, 3),
            _ => throw new InvalidOperationException("Unexpected range after game pause.")
        });
        await fixture.Scheduler.CheckOnceAsync();
        await WithTimeout(body.Waiting.Task);
        fixture.Game = true;
        fixture.Scheduler.ObserveGame();
        await WithTimeout(fixture.Scheduler.WaitForDownloadAsync());
        Require(fixture.ManifestRequests == 1 && fixture.DownloadRequests == 1 &&
            new FileInfo(fixture.PackagePath(".partial")).Length == 3 &&
            fixture.Scheduler.Snapshot.State == "pausedForGame", "game cancels the stream and keeps bytes");
        fixture.Game = false;
        fixture.Scheduler.ObserveGame();
        await fixture.CheckAndWait();
        Require(fixture.DownloadRequests == 2 && fixture.Scheduler.Snapshot.State == "ready", "close game and resume");
    }

    private static async Task BlockNewRequestsAsync()
    {
        Require(new GameProcessSnapshotCache(new FailedSnapshotSource()).ObserveForNetwork() ==
            GameNetworkObservation.Unknown, "process listing failure is unknown");
        foreach (var observation in new[] { GameNetworkObservation.Running, GameNetworkObservation.Unknown })
        {
            await using var fixture = new Fixture();
            File.WriteAllBytes(fixture.PackagePath(".partial"), fixture.Package[..3]);
            fixture.Download = (request, _) =>
            {
                Require(Start(request) == 3, "first send uses Range");
                fixture.Game = observation == GameNetworkObservation.Running;
                fixture.GameObservationFailed = observation == GameNetworkObservation.Unknown;
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.RequestedRangeNotSatisfiable));
            };
            await fixture.CheckAndWait();
            Require(fixture.ManifestRequests == 1 && fixture.DownloadRequests == 1 &&
                fixture.Scheduler.Snapshot.State == "pausedForGame", "running or unreadable game blocks the 416 retry");
        }
        await using var unknown = new Fixture { GameObservationFailed = true };
        await unknown.CheckAndWait();
        Require(unknown.ManifestRequests == 0 && unknown.DownloadRequests == 0 &&
            unknown.Scheduler.Snapshot.State == "pausedForGame", "unknown observation blocks the first request");
    }

    private static async Task ConcurrentHardLinkAsync()
    {
        await using var fixture = new Fixture();
        var partial = fixture.PackagePath(".partial");
        var target = Directory.CreateTempSubdirectory("sb-link-target-");
        try { await ConcurrentHardLinkAsync(fixture, partial, target.FullName); }
        finally { target.Delete(recursive: true); }
    }

    private static async Task ConcurrentHardLinkAsync(Fixture fixture, string partial, string target)
    {
        var probe = Path.Combine(target, "link-probe");
        var link = Path.Combine(target, "competing-hard-link");
        File.WriteAllText(probe, "probe");
        if (!CreateHardLinkW(link, probe, IntPtr.Zero))
        {
            SkipLink("下载期间并发创建硬链接", Marshal.GetLastWin32Error());
            return;
        }
        File.Delete(link);

        var body = new PausingBody(fixture.Package[..3]);
        fixture.Download = (_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            { Content = new StreamContent(body) });
        await WithTimeout(fixture.Scheduler.CheckOnceAsync());
        var linkedDuringDownload = false;
        try
        {
            await WithTimeout(body.Waiting.Task);
            try
            {
                using var competingWriter = new FileStream(partial, FileMode.Open, FileAccess.Write,
                    FileShare.ReadWrite | FileShare.Delete);
                Require(false, "an active download excludes other data writers");
            }
            catch (IOException error) when (error.HResult == unchecked((int)0x80070020)) { }

            var attempt = await Task.Run(() =>
            {
                Require(CreateHardLinkW(link, probe, IntPtr.Zero),
                    "the link destination accepts an unlocked source during the download");
                File.Delete(link);
                var linked = CreateHardLinkW(link, partial, IntPtr.Zero);
                return (linked, error: Marshal.GetLastWin32Error());
            }).WaitAsync(TimeSpan.FromSeconds(10));
            linkedDuringDownload = attempt.linked;
            Require(linkedDuringDownload ? File.Exists(link) : attempt.error == 32 && !File.Exists(link),
                $"CreateHardLinkW must create the link or report sharing violation 32; got {attempt.error}");
        }
        finally
        {
            fixture.Game = true;
            fixture.Scheduler.ObserveGame();
            await WithTimeout(fixture.Scheduler.WaitForDownloadAsync());
        }
        Require(File.ReadAllBytes(partial).SequenceEqual(fixture.Package[..3]), "partial stays intact after link attempt");
        if (linkedDuringDownload)
        {
            // Some Windows filesystems permit a link while the source denies data access.
            // The next attempt must reject that partial before sending a package request.
            fixture.Game = false;
            fixture.Scheduler.ObserveGame();
            await fixture.CheckAndWait();
            Require(fixture.Scheduler.Snapshot.State == "failed" && fixture.DownloadRequests == 1 &&
                File.ReadAllBytes(partial).SequenceEqual(fixture.Package[..3]),
                "a partial linked during download is rejected on resume without writing or requesting bytes");
            File.Delete(link);
        }
        Require(CreateHardLinkW(link, partial, IntPtr.Zero),
            "the same source and destination allow linking after the download releases the source");
    }

    private static async Task RejectInvalidPackagesAsync()
    {
        await using (var shortPackage = new Fixture())
        {
            var partial = shortPackage.PackagePath(".partial");
            var sawWrittenPrefix = false;
            var body = new ShortBody(shortPackage.Package[..3], () =>
                sawWrittenPrefix = new FileInfo(partial).Length == 3);
            shortPackage.Download = (_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = new StreamContent(body) });
            await shortPackage.CheckAndWait();
            Require(sawWrittenPrefix && !File.Exists(partial) && shortPackage.Store.ReadReady() is null &&
                shortPackage.Scheduler.Snapshot.State == "failed", "streamed short package is written and then deleted");
        }

        await using (var tampered = new Fixture())
        {
            await tampered.CheckAndWait();
            Require(tampered.Store.ReadReady() is not null, "fixture publishes initial ready record" + tampered.FailureDetails());
            var path = tampered.PackagePath(".exe");
            File.WriteAllBytes(path, new byte[tampered.Package.Length]);
            tampered.Download = (_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            await tampered.CheckAndWait();
            Require(tampered.DownloadRequests == 2 && tampered.PublisherChecks == 1 &&
                tampered.Scheduler.Snapshot.State == "failed" && !File.Exists(path) && tampered.Store.ReadReady() is null,
                "same-length tampered cache fails hash before publisher verification or reuse");
        }

        await using (var rejected = new Fixture { RejectPublisher = true })
        {
            await rejected.CheckAndWait();
            Require(rejected.PublisherChecks == 1 && rejected.PublisherFile == rejected.Sha + ".exe" &&
                rejected.Scheduler.Snapshot.State == "failed" && !File.Exists(rejected.PackagePath(".exe")) &&
                !File.Exists(rejected.ReadyPath), "publisher failure on the final name leaves no ready record" + rejected.FailureDetails());
        }

        await using var swapped = new Fixture();
        await swapped.CheckAndWait();
        Require(swapped.Store.ReadReady() is not null, "fixture binds ready to the verified file ID");
        var original = swapped.PackagePath(".exe");
        File.Move(original, original + ".saved");
        File.WriteAllBytes(original, swapped.Package);
        Require(swapped.Store.ReadReady() is null, "same name and bytes cannot substitute a different file ID");
    }

    private static async Task StopOnBrakeAsync()
    {
        await using var fixture = new Fixture();
        var body = new PausingBody(fixture.Package[..3]);
        fixture.Download = (_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(body) });
        await fixture.Scheduler.CheckOnceAsync();
        await WithTimeout(body.Waiting.Task);
        fixture.SeedReady();
        using var holdReady = new FileStream(fixture.ReadyPath, FileMode.Open, FileAccess.Read, FileShare.Read);
        fixture.Manifest = fixture.SignedV3(fixture.Release with { Paused = true }, Now.AddSeconds(1));
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "paused" && File.Exists(fixture.ReadyPath) &&
            fixture.Store.ReadReady() is null &&
            new FileInfo(fixture.PackagePath(".partial")).Length == 3 &&
            fixture.Store.ReadState().LastSeenIssuedAt == Now.AddSeconds(1) &&
            fixture.Store.ReadState().Failures.Count == 0 &&
            fixture.Diagnostics.Any(item => item.Contains("step=clear-ready", StringComparison.Ordinal)),
            "brake persists the watermark and revokes a ready file that cannot be deleted");
    }

    private static async Task DecisionsAsync()
    {
        await using var fixture = new Fixture();
        var releases = new[] { fixture.Release with { Paused = true }, fixture.Release,
            fixture.Release with { RolloutPercent = 0 }, fixture.Release };
        for (var i = 0; i < releases.Length; i++)
        {
            if (i == 3) fixture.Store.AddBlockedVersion(Version);
            if (i < 3) fixture.SeedReady();
            fixture.Manifest = fixture.SignedV3(releases[i], Now.AddSeconds(i), i == 1 ? [Version] : []);
            await fixture.CheckAndWait();
            Require(fixture.DownloadRequests == 0 && fixture.Store.ReadReady() is null &&
                fixture.Scheduler.Snapshot.State == (i == 0 ? "paused" : "idle"), "barred version never downloads");
        }
    }

    private static async Task ReplayAndFallbackAsync()
    {
        await using var fixture = new Fixture(twoMirrors: true);
        fixture.Store.UpdateState(state => state with
        {
            LastSeenIssuedAt = Now,
            LastSeenPayloadSha256 = FlutterInstallerManifestV3.Read(fixture.Manifest).PayloadSha256()
        });
        fixture.Manifest = fixture.SignedV3(fixture.Release, Now.AddSeconds(-1));
        await fixture.CheckAndWait();
        Require(fixture.Store.ReadState().LastSeenIssuedAt == Now && fixture.DownloadRequests == 0, "replayed manifest does not advance state");
        fixture.ManifestHosts.Clear();
        fixture.JapanManifest = fixture.SignedV3(fixture.Release with { Paused = true }, Now.AddSeconds(1));
        await fixture.CheckAndWait();
        Require(fixture.ManifestHosts.SequenceEqual(["hk.example.invalid", "jp.example.invalid"]) &&
            fixture.Store.ReadState().LastSeenIssuedAt == Now.AddSeconds(1) &&
            fixture.Scheduler.Snapshot.State == "paused", "replayed domestic mirror yields to the next signed v3");
        fixture.Manifest = fixture.JapanManifest = null;
        foreach (var useV1 in new[] { false, true })
        {
            fixture.V2Unavailable = useV1;
            fixture.LegacyProtocols.Clear();
            await fixture.CheckAndWait();
            Require(fixture.LegacyProtocols.SequenceEqual(useV1 ? new[] { "/v2.json", "/v1.json" } : ["/v2.json"]) &&
                fixture.Scheduler.Snapshot is { State: "notifyOnly", Version: Version } && fixture.DownloadRequests == 0,
                "signed v2/v1 fallback only reports availability");
        }
    }

    private static async Task PreferencesAsync()
    {
        await using var fixture = new Fixture();
        using var bridge = new FlutterUpdateBridgeDispatcher(null, () => "0.7.4", () => 1,
            null, null, fixture.Scheduler, (generation, payload) =>
                BridgeEnvelope.Event(FlutterUpdateBridgeDispatcher.AutoChangedEventName, generation, 0, payload));
        var events = new ConcurrentQueue<BridgeEnvelope>();
        bridge.EventReady += events.Enqueue;
        var changed = FlutterUpdateBridgeDispatcher.AutoPreferencesRequestName;
        var read = FlutterUpdateBridgeDispatcher.AutoStateRequestName;
        var initial = await Request(read, new { schemaVersion = 1 });
        Require(initial.Payload.GetProperty("enabled").GetBoolean() &&
            !initial.Payload.GetProperty("testChannel").GetBoolean(), "defaults are enabled and stable");
        var rejected = await Request(changed, new { schemaVersion = 1, enabled = false, extra = true });
        Require(rejected.Status == BridgeResponseStatuses.Error && fixture.Scheduler.Snapshot.Enabled, "extra fields reject atomically");
        var body = new PausingBody(fixture.Package[..3]);
        fixture.Download = (_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(body) });
        await fixture.Scheduler.CheckOnceAsync();
        await WithTimeout(body.Waiting.Task);
        fixture.SeedReady();
        var disabled = await Request(changed, new { schemaVersion = 1, enabled = false, testChannel = true });
        await WithTimeout(fixture.Scheduler.WaitForDownloadAsync());
        await fixture.CheckAndWait();
        Require(disabled.Status == BridgeResponseStatuses.Ok && disabled.Payload.GetProperty("state").GetString() == "disabled" &&
            fixture.Scheduler.Snapshot.TestChannel && fixture.ManifestRequests == 2 && fixture.DownloadRequests == 1 &&
            fixture.Store.ReadReady() is null && new FileInfo(fixture.PackagePath(".partial")).Length == 3,
            "disable cancels downloads, revokes ready and permits only status checks while preserving partial");
        Require(events.Any(value => value.Name == FlutterUpdateBridgeDispatcher.AutoChangedEventName &&
            value.Payload.GetProperty("state").GetString() == "disabled") &&
            events.All(value => value.Payload.EnumerateObject().All(property =>
                property.Name is "schemaVersion" or "enabled" or "testChannel" or "state" or "version" or "progress"
                    or "currentVersionBlocked" or "endOfServiceAt" or "updateUnavailableReason" or "serviceModes" or "manualInstallable")),
            "events publish only public state");

        async Task<BridgeEnvelope> Request(string name, object payload) =>
            (await bridge.DispatchAsync(BridgeEnvelope.Request(name, "auto-test", 1, payload))).Response;
    }

    // Automatic updates off, the app stays open: a newer release is reported, never fetched.
    private static async Task DisabledStillReportsAsync()
    {
        await using var fixture = new Fixture();
        fixture.Scheduler.SetPreferences(false, null);
        var older = fixture.Release with { Version = "0.7.4", AutoInstallFrom = "0.7.4" };
        fixture.Manifest = fixture.SignedV3(older, Now);
        await fixture.CheckAndWait();
        Quiet(null, "no newer release, no notice");
        var told = new List<AutoUpdateSnapshot>();
        fixture.Scheduler.Changed += told.Add;
        fixture.Manifest = fixture.SignedV3(fixture.Release, Now.AddSeconds(1));
        await fixture.CheckAndWait();
        Quiet(Version, "the next check reports the new release");
        Require(told.Any(value => value is { State: "disabled", Version: Version }), "an open client is told without a restart");

        var next = 1;
        foreach (var useV1 in new[] { false, true })
        {
            fixture.Manifest = fixture.SignedV3(older, Now.AddSeconds(++next));
            await fixture.CheckAndWait();
            Quiet(null, "dark before the older feed answers");
            fixture.Manifest = null;
            fixture.V2Unavailable = useV1;
            fixture.LegacyProtocols.Clear();
            await fixture.CheckAndWait();
            Quiet(Version, "the older signed feeds light it by themselves");
            Require(fixture.LegacyProtocols.SequenceEqual(useV1 ? new[] { "/v2.json", "/v1.json" } : ["/v2.json"]), "which feed answered");
        }
        fixture.Online = false;
        await fixture.CheckAndWait();
        Quiet(Version, "a check that cannot run keeps the last answer");
        fixture.Online = true;

        // Named only when the user can install it by hand.
        foreach (var (release, blocked, version) in new (FlutterUpdateChannelRelease, string[], string?)[] {
            (older, [], null), (fixture.Release with { RolloutPercent = 0 }, [], Version),
            (older, [], null), (fixture.Release with { AutoInstallFrom = "0.7.4.1" }, [], Version),
            (fixture.Release with { Paused = true }, [], null), (fixture.Release, [], Version),
            (fixture.Release, [Version], null), (fixture.Release, [], Version), (older, [], null) })
        {
            fixture.Manifest = fixture.SignedV3(release, Now.AddSeconds(++next), blocked);
            await fixture.CheckAndWait();
            Quiet(version, "step " + next);
        }

        // Turning updates off keeps what is already known; another channel starts over.
        fixture.Scheduler.SetPreferences(true, null);
        fixture.Manifest = null;
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot is { State: "notifyOnly", Version: Version }, "enabled fallback is unchanged");
        fixture.Scheduler.SetPreferences(false, null);
        Quiet(Version, "turning updates off keeps the notice");
        fixture.Scheduler.SetPreferences(null, true);
        Quiet(null, "another channel starts over");
        fixture.Scheduler.SetPreferences(null, false);

        // Known before a game started: still known when updates are turned off during it.
        fixture.Scheduler.SetPreferences(true, null);
        await fixture.CheckAndWait();
        fixture.Game = true;
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot is { State: "pausedForGame", Version: Version }, "paused for the game");
        fixture.Scheduler.SetPreferences(false, null);
        Quiet(Version, "a game does not make it forget");
        fixture.Game = false;

        // Found by hand, then taken back.
        fixture.Manifest = fixture.SignedV3(older, Now.AddSeconds(++next));
        await fixture.CheckAndWait();
        Quiet(null, "nothing newer");
        var scheduler = fixture.Scheduler;
        var manual = new ManualSource(() => { }, () => scheduler.Snapshot.TestChannel ? "0.7.4.9" : Version);
        using var bridge = new FlutterUpdateBridgeDispatcher(manual, () => "0.7.4", () => 1, null, null, fixture.Scheduler,
            (generation, payload) => BridgeEnvelope.Event(FlutterUpdateBridgeDispatcher.AutoChangedEventName, generation, 0, payload));
        await CheckByHand(Version);
        Quiet(Version, "a check by hand is known here too");
        fixture.Manifest = fixture.SignedV3(fixture.Release with { Paused = true }, Now.AddMinutes(10));
        await fixture.CheckAndWait();
        Quiet(Version, "a manifest a check by hand refuses is no news");
        fixture.Manifest = fixture.SignedV3(fixture.Release with { Paused = true }, Now.AddMinutes(10).AddSeconds(1));
        fixture.Clock = Now.AddMinutes(10);
        await fixture.CheckAndWait();
        Quiet(null, "a paused release is taken back");

        // The channel is switched while a check by hand is running.
        var switches = 1;
        manual.Before = () => { if (switches-- > 0) scheduler.SetPreferences(null, !scheduler.Snapshot.TestChannel); };
        await CheckByHand("0.7.4.9");
        Quiet("0.7.4.9", "the answer belongs to the chosen channel");
        switches = 2;
        await CheckByHand("0.7.4.9");
        Quiet("0.7.4.9", "switched there and back");
        switches = int.MaxValue;
        var refused = (await Ask()).Status;
        Require(refused == BridgeResponseStatuses.Error, "an answer about the wrong channel is never handed out");
        Quiet(null, "nor shown");
        switches = 0;
        scheduler.SetPreferences(null, false);

        // A check by hand that is overtaken by a newer answer asks again.
        var overtaken = true;
        manual.Before = () =>
        {
            if (!overtaken) return;
            overtaken = false;
            fixture.Manifest = fixture.SignedV3(fixture.Release with { Paused = true }, Now.AddMinutes(10).AddSeconds(2));
            fixture.CheckAndWait().GetAwaiter().GetResult();
            manual.Answer = () => null;
        };
        var late = await Ask();
        Require(late.Payload.GetProperty("state").GetString() == "up-to-date", "the late answer is dropped");
        Quiet(null, "a paused release is not lit again");

        // Turning updates on and off does not bring back what a fallback check took back.
        manual.Before = () => { };
        manual.Answer = () => Version;
        await CheckByHand(Version);
        fixture.Manifest = fixture.SignedV3(older, Now.AddMinutes(10).AddSeconds(3));
        await fixture.CheckAndWait();
        scheduler.SetPreferences(true, null);
        scheduler.SetPreferences(false, null);
        Quiet(null, "off and on again");

        // Found by hand with updates on, then taken back: the client is told although nothing else shows.
        scheduler.SetPreferences(true, null);
        await CheckByHand(Version);
        Require(scheduler.Snapshot is { Enabled: true, ManualInstallable: true }, "found with updates on");
        fixture.Manifest = fixture.SignedV3(fixture.Release, Now.AddMinutes(10).AddSeconds(4), [Version]);
        await fixture.CheckAndWait();
        Require(scheduler.Snapshot is { State: "idle", Version: null, ManualInstallable: false }, "taken back with updates on");
        // An outdated manifest says nothing, and neither do the older feeds next to it.
        fixture.Manifest = fixture.SignedV3(fixture.Release, Now.AddMinutes(10));
        fixture.LegacyProtocols.Clear();
        await fixture.CheckAndWait();
        Require(scheduler.Snapshot is { State: "idle", ManualInstallable: false } && fixture.LegacyProtocols.Count == 0, "outdated manifest");
        scheduler.SetPreferences(false, null);
        Quiet(null, "still taken back after turning updates off");

        // Paused, then a game: neither the game state nor turning updates off offers it.
        scheduler.SetPreferences(true, null);
        fixture.Manifest = fixture.SignedV3(fixture.Release with { Paused = true }, Now.AddMinutes(10).AddSeconds(5));
        await fixture.CheckAndWait();
        Require(scheduler.Snapshot is { State: "paused", Version: Version }, "paused while updates are on");
        fixture.Game = true;
        for (var i = 0; i < 2; i++)
        {
            await fixture.CheckAndWait();
            Require(scheduler.Snapshot is { State: "pausedForGame", Version: null }, "a game does not offer it");
        }
        scheduler.SetPreferences(false, null);
        Quiet(null, "nor does turning updates off");

        async Task<BridgeEnvelope> Ask() => (await bridge.DispatchAsync(BridgeEnvelope.Request(
            FlutterUpdateBridgeDispatcher.RequestName, "manual-test", 1, new { schemaVersion = 1 }))).Response;
        async Task CheckByHand(string version)
        {
            var reply = await Ask();
            Require(reply.Payload.GetProperty("state").GetString() == "available" &&
                reply.Payload.GetProperty("availableVersion").GetString() == version, "found by hand: " + version);
        }

        void Quiet(string? version, string step)
        {
            var snapshot = fixture.Scheduler.Snapshot;
            Require(snapshot is { State: "disabled", Enabled: false } && snapshot.Version == version,
                $"{step} (state={snapshot.State} version={snapshot.Version})");
            Require(fixture.DownloadRequests == 0 && fixture.Store.ReadReady() is null && !fixture.Store.ReadState().Enabled,
                step + ": nothing is downloaded or prepared and the choice stays");
        }
    }

    private static async Task ReplaceMetadataAsync()
    {
        await using var fixture = new Fixture();
        var store = fixture.Store;
        store.UpdateState(state => state with { Enabled = false });
        store.UpdateState(state => state with { Enabled = true, TestChannel = true });
        var updated = store.ReadState();
        Require(updated.Enabled && updated.TestChannel, "existing state.json is replaced");

        var fileName = fixture.Sha + ".exe";
        var packagePath = fixture.PackagePath(".exe");
        File.WriteAllBytes(packagePath, fixture.Package);
        var ready = new AutoUpdateReady(Version, fixture.Sha, fixture.Package.Length, fileName,
            Convert.ToBase64String(fixture.Manifest!), Now);
        var directories = store.OpenDirectories();
        using var package = directories.Downloads.Open(fileName)!;
        store.WriteReady(ready, package);
        var next = ready with { PreparedAt = Now.AddMinutes(1) };
        store.WriteReady(next, package);
        Require(store.ReadReady()?.PreparedAt == next.PreparedAt, "existing ready.json is replaced");
    }

    private static async Task ReplaceInvalidInstallIdentityAfterFallbackAsync()
    {
        await using var fixture = new Fixture();
        var directories = fixture.Store.OpenDirectories();
        var path = Path.Combine(directories.Root.Path, "install-id");
        File.WriteAllText(path, new string('A', 32));
        string fallback;
        using (AutoUpdateStore.LockMetadata(directories.Root))
        {
            fallback = AutoUpdateInstallIdentity.ReadOrCreate(fixture.Root);
            Require(AutoUpdateInstallIdentity.ReadOrCreate(fixture.Root) == fallback &&
                File.ReadAllText(path) == new string('A', 32), "identity fallback is stable while storage is busy");
        }
        var persisted = AutoUpdateInstallIdentity.ReadOrCreate(fixture.Root);
        Require(persisted != fallback && FlutterUpdateChannelRelease.IsLowerHex(persisted, 32) &&
            File.ReadAllText(path) == persisted, "successful identity replacement takes precedence over the fallback");
    }

    private static async Task RejectLinkedMetadataAsync()
    {
        await using var fixture = new Fixture();
        var outside = Directory.CreateDirectory(Path.Combine(fixture.Root, "outside")).FullName;
        var sentinel = Path.Combine(outside, "sentinel.txt");
        File.WriteAllText(sentinel, "keep");
        var directories = fixture.Store.OpenDirectories();
        using var writer = AutoUpdateStore.LockMetadata(directories.Root);
        var state = Path.Combine(directories.Root.Path, "state.json");
        if (CreateHardLinkW(state, sentinel, IntPtr.Zero))
        {
            RequireMetadataReplacementRejected(directories.Root, "state.json");
            Require(File.ReadAllText(state) == "keep", "metadata hard link is kept");
        }
        else SkipLink("状态文件硬链接", Marshal.GetLastWin32Error());

        if (TryJunction(fixture.ReadyPath, outside))
        {
            RequireMetadataReplacementRejected(directories.Root, "ready.json");
            Require((File.GetAttributes(fixture.ReadyPath) & FileAttributes.ReparsePoint) != 0 &&
                File.ReadAllText(Path.Combine(fixture.ReadyPath, "sentinel.txt")) == "keep",
                "metadata junction is kept");
        }
        Require(File.ReadAllText(sentinel) == "keep", "external metadata sentinel is unchanged");
        // Remove the junction fixture itself (not its target) so the fixture folder can be deleted.
        if (Directory.Exists(fixture.ReadyPath) &&
            (File.GetAttributes(fixture.ReadyPath) & FileAttributes.ReparsePoint) != 0)
            Directory.Delete(fixture.ReadyPath);
    }

    private static void RequireMetadataReplacementRejected(AutoUpdateDirectory directory, string name)
    {
        try
        {
            AutoUpdateStore.ReplaceMetadata(directory, name, stream => stream.Write("replacement"u8), _ => { });
        }
        catch (InvalidDataException error) when (error.Message == "unsafe-auto-update-file") { return; }
        catch (IOException error) when (error.Message == "auto-update-file-open") { return; }
        throw new InvalidOperationException("unsafe metadata destination was not rejected during verification: " + name);
    }

    private static async Task StorageAsync()
    {
        await using var fixture = new Fixture();
        var folder = Path.GetDirectoryName(fixture.PackagePath(".partial"))!;
        var state = Path.Combine(fixture.Root, "auto-update", "state.json");
        var ready = Path.Combine(fixture.Root, "auto-update", "ready.json");
        File.WriteAllText(state, "{");
        File.WriteAllText(ready, "{");
        Require(fixture.Store.ReadState().Enabled && !fixture.Store.ReadState().TestChannel &&
            fixture.Store.ReadReady() is null, "corrupt documents read as defaults");
        var stale = Path.Combine(folder, new string('b', 64) + ".exe");
        var stalePartial = Path.Combine(folder, new string('c', 64) + ".partial");
        var unowned = Path.Combine(folder, new string('B', 64) + ".partial");
        var nested = Directory.CreateDirectory(Path.Combine(folder, new string('d', 64) + ".exe")).FullName;
        var kept = new List<string>
        {
            unowned, Path.Combine(nested, Path.GetFileName(stale)),
            Path.Combine(folder, new string('b', 63) + "g.exe"),
            Path.Combine(folder, new string('b', 64) + ".zip"),
            Path.Combine(Path.GetDirectoryName(folder)!, Path.GetFileName(stale)),
            Path.Combine(folder, new string('0', 64) + ".exe")
        };
        foreach (var file in kept.Append(stale).Append(stalePartial)) File.WriteAllText(file, "keep");
        using var held = new FileStream(kept[^1], FileMode.Open, FileAccess.Read, FileShare.Read);
        var outside = Directory.CreateDirectory(Path.Combine(fixture.Root, "outside")).FullName;
        var outsideFile = Path.Combine(outside, Path.GetFileName(stale));
        File.WriteAllText(outsideFile, "keep");
        kept.Add(outsideFile);
        var hardLink = Path.Combine(folder, new string('f', 64) + ".partial");
        if (CreateHardLinkW(hardLink, outsideFile, IntPtr.Zero)) kept.Add(hardLink);
        else SkipLink("硬链接", Marshal.GetLastWin32Error());
        var junction = Path.Combine(folder, new string('a', 64) + ".exe");
        if (TryJunction(junction, outside)) kept.Add(Path.Combine(junction, Path.GetFileName(outsideFile)));
        fixture.FreeBytes = fixture.Release.DownloadBytes + AutoUpdateDownloader.DiskReserve - 1;
        fixture.Online = false;
        await fixture.CheckAndWait();
        Require(fixture.ManifestRequests == 0, "device admission blocks manifest requests");
        fixture.Online = true;
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "lowDisk" && fixture.DownloadRequests == 0 &&
            fixture.Store.ReadState().Failures.Count == 0, "low disk skips network download and failure count");
        Require(!File.Exists(stale) && !File.Exists(stalePartial), "cleanup continues past undeletable entries");
        foreach (var file in kept)
            Require(File.Exists(file) && File.ReadAllText(file) == "keep",
                "cleanup keeps the contents of " + Path.GetRelativePath(fixture.Root, file));
        fixture.FreeBytes = long.MaxValue;
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "ready" && fixture.DownloadRequests == 1,
            "undeletable old package does not block a new download");
    }

    private static async Task CurrentCaseAliasAsync()
    {
        await using var fixture = new Fixture();
        var path = Path.Combine(Path.GetDirectoryName(fixture.PackagePath(".partial"))!,
            fixture.Sha.ToUpperInvariant() + ".partial");
        File.WriteAllText(path, "keep");
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "failed" && fixture.DownloadRequests == 0 &&
            File.ReadAllText(path) == "keep" && fixture.Store.ReadReady() is null,
            "current SHA with different case is unavailable without touching its contents");
        File.Delete(path);
        await fixture.CheckAndWait();
        Require(fixture.Scheduler.Snapshot.State == "failed" && fixture.DownloadRequests == 0,
            "case alias suspends the current candidate for the session");
    }

    private static async Task UnsafeCurrentStorageAsync()
    {
        await using var fixture = new Fixture();
        var outside = Directory.CreateDirectory(Path.Combine(fixture.Root, "outside")).FullName;
        var sentinel = Path.Combine(outside, "keep");
        File.WriteAllText(sentinel, "keep");
        var partial = fixture.PackagePath(".partial");
        if (CreateHardLinkW(partial, sentinel, IntPtr.Zero))
        {
            await fixture.CheckAndWait();
            Require(fixture.Scheduler.Snapshot.State == "failed" && fixture.DownloadRequests == 0 &&
                File.ReadAllText(partial) == "keep" && File.ReadAllText(sentinel) == "keep",
                "current hard link is rejected before truncation and download");
        }
        else SkipLink("当前包硬链接", Marshal.GetLastWin32Error());

        var alias = Path.Combine(fixture.Root, "ancestor-link");
        if (TryJunction(alias, outside))
        {
            var staleRoot = Directory.CreateDirectory(Path.Combine(outside, "profile", "auto-update", "downloads"));
            var stale = Path.Combine(staleRoot.FullName, new string('c', 64) + ".exe");
            File.WriteAllText(stale, "keep");
            await using var scheduler = fixture.CreateScheduler(Path.Combine(alias, "profile"));
            var requests = fixture.ManifestRequests;
            await WithTimeout(scheduler.CheckOnceAsync());
            Require(scheduler.Snapshot.State == "failed" && fixture.ManifestRequests == requests &&
                File.ReadAllText(stale) == "keep" &&
                fixture.Diagnostics.Any(item => item.Contains("reason=unsafe-auto-update-directory", StringComparison.Ordinal)),
                "ancestor junction disables automatic updates before sending or deleting");
        }
    }

    private static bool TryJunction(string link, string target)
    {
        Directory.CreateDirectory(link);
        using var handle = CreateFileW(link, 0x40000000, FileShare.ReadWrite | FileShare.Delete, IntPtr.Zero, 3,
            0x02200000, IntPtr.Zero); // GENERIC_WRITE, OPEN_EXISTING, BACKUP_SEMANTICS | OPEN_REPARSE_POINT
        var error = Marshal.GetLastWin32Error();
        if (!handle.IsInvalid)
        {
            var substitute = Encoding.Unicode.GetBytes(@"\??\" + target);
            var print = Encoding.Unicode.GetBytes(target);
            using var buffer = new MemoryStream();
            using var writer = new BinaryWriter(buffer);
            writer.Write(0xA0000003u); // IO_REPARSE_TAG_MOUNT_POINT
            writer.Write(checked((ushort)(12 + substitute.Length + print.Length)));
            writer.Write((ushort)0);
            writer.Write((ushort)0);
            writer.Write((ushort)substitute.Length);
            writer.Write((ushort)(substitute.Length + 2));
            writer.Write((ushort)print.Length);
            writer.Write(substitute);
            writer.Write((ushort)0);
            writer.Write(print);
            writer.Write((ushort)0);
            var data = buffer.ToArray();
            if (DeviceIoControl(handle, 0x000900A4, data, data.Length, IntPtr.Zero, 0, out _, IntPtr.Zero)) return true;
            error = Marshal.GetLastWin32Error();
        }
        handle.Dispose();
        Directory.Delete(link);
        SkipLink("联接点", error);
        return false;
    }

    private static void SkipLink(string kind, int error)
    {
        Require(error is 1 or 5 or 50 or 1314, kind + " creation returned unexpected error " + error);
        Console.WriteLine($"跳过 {kind}：Windows 错误 {error}");
    }

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreateHardLinkW(string name, string existing, IntPtr security);

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetShortPathNameW(string path, StringBuilder output, uint capacity);

    internal static string? ShortPathOrSkip(string path, string scenario)
    {
        var result = new StringBuilder(32768);
        var size = GetShortPathNameW(path, result, (uint)result.Capacity);
        var error = Marshal.GetLastWin32Error();
        if (size == 0)
            Require(error is 1 or 5 or 50, "GetShortPathNameW returned unexpected error " + error);
        else
        {
            Require(size < result.Capacity, "GetShortPathNameW output exceeded the buffer");
            if (!string.Equals(Path.GetFileName(path), Path.GetFileName(result.ToString()), StringComparison.OrdinalIgnoreCase))
                return result.ToString();
        }
        Console.WriteLine($"跳过 {scenario}：无法取得 8.3 短路径");
        return null;
    }

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, FileShare share,
        IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DeviceIoControl(SafeFileHandle handle, uint code, byte[] input, int inputLength,
        IntPtr output, int outputLength, out int returned, IntPtr overlapped);

    private static Task WithTimeout(Task task) => task.WaitAsync(TimeSpan.FromSeconds(10));
    private static long? Start(HttpRequestMessage request) => request.Headers.Range?.Ranges.Single().From;
    private static HttpResponseMessage Ok(byte[] bytes) => new(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) };
    private static HttpResponseMessage Partial(byte[] bytes, int offset, int? total = null)
    {
        var response = new HttpResponseMessage(HttpStatusCode.PartialContent) { Content = new ByteArrayContent(bytes[offset..]) };
        response.Content.Headers.ContentRange = new ContentRangeHeaderValue(offset, bytes.Length - 1, total ?? bytes.Length);
        return response;
    }
    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException("Auto update: " + message);
    }

    // The older feeds always offer the release here, so only the v3 answer can hold it back.
    private static async Task ManualFollowsPauseAndBlockAsync()
    {
        await using var fixture = new Fixture(manualV3: true) { ManualV3 = _ => null };
        fixture.Scheduler.SetPreferences(false, null);
        using var source = fixture.CreateSource(fixture.Root, () => { });
        var second = 0;
        byte[] Next(FlutterUpdateChannelRelease release, params string[] blocked) =>
            fixture.SignedV3(release, Now.AddSeconds(++second), blocked);
        var paused = fixture.Release with { Paused = true };
        foreach (var (step, bytes, offered) in new[] {
            ("paused", Next(paused), false), ("the pause is lifted", Next(fixture.Release), true),
            ("blocked", Next(fixture.Release, Version), false), ("no longer blocked", Next(fixture.Release), true),
            ("another version is blocked", Next(fixture.Release, "0.7.4.1"), true),
            ("not in the rollout yet", Next(fixture.Release with { RolloutPercent = 0 }), true),
            ("too old for the automatic install", Next(fixture.Release with { AutoInstallFrom = "0.7.4.1" }), true) })
        {
            fixture.ManualV3 = _ => bytes;
            fixture.LegacyProtocols.Clear();
            var check = await source.CheckForUpdateAsync();
            Require(offered ? check is { Status: "available", Version: Version } : check is { Status: "up-to-date", Version: null },
                $"by hand: {step} ({check.Status})");
            Require(fixture.LegacyProtocols.All(path => path == "/v3.json"), "the older feeds do not overrule it: " + step);
        }

        // One mirror fails: the one that was read decides, whichever it is.
        foreach (var broken in new[] { "jp.example.invalid", "hk.example.invalid" })
            foreach (var release in new[] { paused, fixture.Release })
            {
                var bytes = Next(release);
                fixture.ManualV3 = host => host == broken ? null : bytes;
                var check = await source.CheckForUpdateAsync();
                Require(check.Status == (release.Paused ? "up-to-date" : "available"), $"{broken} fails, paused={release.Paused}");
            }

        // Nothing can be read: a failed check, never "no update".
        fixture.ManualV3 = _ => null;
        fixture.OlderFeedsFail = true;
        string outcome;
        try { outcome = (await source.CheckForUpdateAsync()).Status; }
        catch (HttpRequestException) { outcome = "failed"; }
        Require(outcome == "failed", "unreadable is a failure: " + outcome);
        fixture.OlderFeedsFail = false;

        // In the background the first read fails and the fallback reads v3 again.
        fixture.Manifest = null;
        foreach (var (step, bytes, version) in new (string, byte[], string?)[] {
            ("paused", Next(paused), null), ("lifted", Next(fixture.Release), Version),
            ("blocked", Next(fixture.Release, Version), null), ("unblocked", Next(fixture.Release), Version) })
        {
            fixture.ManualV3 = _ => bytes;
            await Background(step, version);
        }
        // Updates on and off without a new answer: what the fallback took back stays out.
        fixture.ManualV3 = _ => null;
        fixture.OlderFeedsFail = true;
        fixture.Scheduler.NoteManualCheck(new("available", Version), fixture.Scheduler.NewsVersion);
        var withdrawn = Next(paused);
        fixture.ManualV3 = _ => withdrawn;
        await Background("taken back by the fallback", null);
        fixture.Scheduler.SetPreferences(true, null);
        fixture.Scheduler.SetPreferences(false, null);
        Require(fixture.Scheduler.Snapshot is { State: "disabled", Version: null }, "it does not come back with the switch");
        var again = Next(fixture.Release);
        fixture.ManualV3 = _ => again;
        await Background("offered again", Version);

        // A newer manifest is accepted while an older one is on its way: the older one is not used.
        var old = Next(fixture.Release);
        var newest = Next(paused);
        var reads = 0;
        fixture.ManualV3 = _ =>
        {
            if (++reads > 1) return newest;
            var accepted = FlutterInstallerManifestV3.Read(newest);
            Require(fixture.Store.AcceptManifest(accepted.ReadIssuedAt(), accepted.PayloadSha256(), null), "newer manifest accepted");
            return old;
        };
        Require((await source.CheckForUpdateAsync()).Status == "up-to-date" && reads == 2, "the overtaken manifest is read again");
        // Only outdated or no manifests are left: the older feeds, which still offer it, are not asked.
        fixture.OlderFeedsFail = false;
        foreach (var overtaken in new[] { false, true })
            foreach (var next in new[] { old, null })
            {
                if (!overtaken && next is null) continue;
                reads = 0;
                var current = Next(fixture.Release);
                var newer = Next(paused);
                fixture.ManualV3 = _ =>
                {
                    if (!overtaken || ++reads > 1) return next;
                    var accepted = FlutterInstallerManifestV3.Read(newer);
                    fixture.Store.AcceptManifest(accepted.ReadIssuedAt(), accepted.PayloadSha256(), null);
                    return current;
                };
                fixture.LegacyProtocols.Clear();
                var check = await source.CheckForUpdateAsync();
                Require(check is { Status: "channel-unavailable", Version: null } && fixture.LegacyProtocols.All(path => path == "/v3.json"),
                    $"outdated, overtaken={overtaken} readable={next is not null}: {check.Status}");
            }
        fixture.OlderFeedsFail = true;
        var restored = Next(fixture.Release);
        fixture.ManualV3 = _ => restored;
        await Background("restored", Version);

        fixture.ManualV3 = _ => null;
        await Background("a failed check keeps the last answer", Version);
        fixture.OlderFeedsFail = false;
        fixture.Store.UpdateState(state => { state.BlockedVersions.Add(Version); return state; });
        await Background("rolled back on this computer", null);

        async Task Background(string step, string? version)
        {
            await fixture.CheckAndWait();
            var snapshot = fixture.Scheduler.Snapshot;
            Require(snapshot is { State: "disabled", Enabled: false } && snapshot.Version == version && fixture.DownloadRequests == 0,
                $"in the background: {step} (version={snapshot.Version})");
        }
    }

    private sealed class ManualSource(Action before, Func<string?> answer) : IApplicationUpdateSource
    {
        internal Action Before = before;
        internal Func<string?> Answer = answer;
        public Task<ApplicationUpdateCheck> CheckForUpdateAsync(CancellationToken cancellationToken)
        {
            // The answer is decided when the request leaves, not when it returns.
            var version = Answer();
            Before();
            return Task.FromResult(version is null ? new ApplicationUpdateCheck("up-to-date") : new("available", version, "notes"));
        }
        public void Dispose() { }
    }

    private sealed class Fixture : IAsyncDisposable
    {
        private const string KeyId = "auto-update-fixture";
        private readonly RSA _rsa = RSA.Create(2048);
        private readonly Dictionary<string, string> _keys;
        private readonly bool _twoMirrors, _manualV3;
        internal string Root { get; }
        internal bool UsesShortRoot { get; }
        internal byte[] Package { get; } = "test-package"u8.ToArray();
        internal FlutterUpdateChannelRelease Release { get; }
        internal string Sha => Release.DownloadSha256;
        internal AutoUpdateStore Store { get; }
        internal AutoUpdateScheduler Scheduler { get; private set; }
        internal byte[]? Manifest;
        internal byte[]? JapanManifest;
        internal int DownloadRequests;
        internal int ManifestRequests;
        internal volatile bool Game;
        internal volatile bool GameObservationFailed;
        internal volatile bool Online = true;
        internal long FreeBytes = long.MaxValue;
        internal DateTimeOffset Clock = Now;
        internal bool V2Unavailable;
        internal bool OlderFeedsFail;
        // With manualV3 the source reads v3 first, like the released one; by host, null is a failure.
        internal Func<string, byte[]?>? ManualV3;
        internal bool RejectPublisher;
        internal int PublisherChecks;
        internal string? PublisherFile;
        internal string ReadyPath => Path.Combine(Root, "auto-update", "ready.json");
        internal List<string> ManifestHosts { get; } = [];
        internal List<string> LegacyProtocols { get; } = [];
        internal ConcurrentQueue<string> Diagnostics { get; } = new();
        internal string FailureDetails() => $" (state={Scheduler.Snapshot.State} publisherChecks={PublisherChecks} " +
            string.Join(" ", Diagnostics.Where(d => d.Contains("exceptionType=", StringComparison.Ordinal))) + ")";
        internal Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> Download;

        internal Fixture(bool twoMirrors = false, bool shortRoot = false, bool extendedRoot = false, bool manualV3 = false)
        {
            _manualV3 = manualV3;
            _twoMirrors = twoMirrors;
            Root = Path.Combine(Path.GetTempPath(), "starbridge-auto-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Root);
            if (shortRoot && ShortPathOrSkip(Root, "短路径续传及旧包清理") is { } shortPath)
            {
                Root = shortPath;
                UsesShortRoot = true;
            }
            _keys = new() { [KeyId] = _rsa.ToXmlString(false) };
            Release = new(Version, [new("jp", PackageUrl)], Convert.ToHexString(SHA256.HashData(Package)).ToLowerInvariant(),
                Package.Length, "Offline test", 100, "0.7.4", false);
            Manifest = SignedV3(Release, Now);
            var dataRoot = extendedRoot ? @"\\?\" + Path.GetFullPath(Root) : Root;
            Store = new(dataRoot);
            Download = (_, _) => Task.FromResult(Ok(Package));
            Scheduler = CreateScheduler(dataRoot);
        }

        internal AutoUpdateScheduler CreateScheduler(string? dataRoot = null) =>
            new(dataRoot ?? Root, "0.7.4", Platform, _twoMirrors ? [Japan, HongKong] : [Japan],
            _keys, new DeviceNetworkAdmission(() => Online),
            new FakeHandler((request, _) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path.EndsWith("/StarBridge-flutter-delta-v1.json", StringComparison.Ordinal) ||
                    path.EndsWith(FlutterServiceNotice.FileName, StringComparison.Ordinal))
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
                ManifestRequests++;
                var host = request.RequestUri!.Host;
                ManifestHosts.Add(host);
                var response = _twoMirrors && host == "jp.example.invalid" ? JapanManifest : Manifest;
                return Task.FromResult(response is null ? new HttpResponseMessage(HttpStatusCode.NotFound) : Ok(response));
            }),
            new FakeHandler((request, token) => { DownloadRequests++; return Download(request, token); }),
            beforeSend => CreateSource(dataRoot ?? Root, beforeSend),
            () => _twoMirrors, () => GameObservationFailed ? GameNetworkObservation.Unknown :
                Game ? GameNetworkObservation.Running : GameNetworkObservation.NotRunning, () => FreeBytes,
            (file, _, _) =>
            {
                PublisherChecks++;
                PublisherFile = Path.GetFileName(file);
                return RejectPublisher ? Task.FromException(new InvalidDataException()) : Task.CompletedTask;
            }, () => Clock, Diagnostics.Enqueue, markCurrentBlocked: _ => { });

        internal FlutterInstallerUpdateSource CreateSource(string dataRoot, Action beforeSend)
        {
            var source = new FlutterInstallerUpdateSource(new Uri("https://jp.example.invalid/v1.json"),
                [new("jp", "https://jp.example.invalid/v2.json")], Platform, "0.7.4", _keys, new FakeHandler((request, _) =>
                {
                    beforeSend();
                    var path = request.RequestUri!.AbsolutePath;
                    LegacyProtocols.Add(path);
                    if (path == "/v3.json")
                        return Task.FromResult(ManualV3!(request.RequestUri.Host) is { } bytes
                            ? Ok(bytes) : new HttpResponseMessage(HttpStatusCode.NotFound));
                    if (OlderFeedsFail) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
                    return Task.FromResult(path == "/v2.json"
                        ? V2Unavailable ? new HttpResponseMessage(HttpStatusCode.NotFound) : Ok(SignedV2())
                        : Ok(SignedV1()));
                }), diagnostic: Diagnostics.Enqueue);
            return _manualV3 ? source.ConfigureV3([new("jp", "https://jp.example.invalid/v3.json"),
                new("hk", "https://hk.example.invalid/v3.json")], _keys, dataRoot) : source;
        }

        internal byte[] SignedV3(FlutterUpdateChannelRelease release, DateTimeOffset issued, string[]? blocked = null)
        {
            var manifest = new FlutterInstallerManifestV3(3, "flutter", Platform, "inno-setup",
                issued.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture),
                new(release, null), blocked ?? [], KeyId, "");
            return JsonSerializer.SerializeToUtf8Bytes(manifest with { Signature = Sign(manifest.BuildPayload()) }, Json);
        }

        private byte[] SignedV2()
        {
            var manifest = new FlutterInstallerManifestV2("flutter", Platform, "inno-setup", Version,
                Release.DownloadUrls, Package.Length, Sha, Release.Notes, KeyId, "");
            return JsonSerializer.SerializeToUtf8Bytes(manifest with { Signature = Sign(manifest.BuildPayload()) }, Json);
        }

        private byte[] SignedV1()
        {
            var manifest = new FlutterInstallerUpdateSource.Manifest("flutter", Platform, "inno-setup", Version,
                PackageUrl, Sha, Release.Notes, KeyId, "");
            return JsonSerializer.SerializeToUtf8Bytes(manifest with
                { Signature = Sign(FlutterInstallerUpdateSource.BuildPayload(manifest)) }, Json);
        }

        private string Sign(string payload) => Convert.ToBase64String(
            _rsa.SignData(Encoding.UTF8.GetBytes(payload), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
        internal string PackagePath(string suffix)
        {
            var directories = Store.OpenDirectories();
            return Path.Combine(directories.Downloads.Path, AutoUpdateStore.PackageFileName(Sha, suffix));
        }
        internal void SeedReady()
        {
            File.WriteAllBytes(PackagePath(".exe"), Package);
            var directories = Store.OpenDirectories();
            using var package = directories.Downloads.Open(Sha + ".exe")!;
            Store.UpdateState(state => state);
            Store.WriteReady(new(Version, Sha, Package.Length, Sha + ".exe",
                Convert.ToBase64String(Manifest!), Now), package);
            Require(Store.ReadReady() is not null, "fixture ready record is usable before revocation");
        }
        internal async Task CheckAndWait()
        {
            await WithTimeout(Scheduler.CheckOnceAsync());
            await WithTimeout(Scheduler.WaitForDownloadAsync());
        }
        internal async Task RestartAsync()
        {
            await Scheduler.DisposeAsync();
            Scheduler = CreateScheduler();
        }
        public async ValueTask DisposeAsync()
        {
            await Scheduler.DisposeAsync();
            _rsa.Dispose();
            RemoveFixtureTree(Root);
        }
    }

    /// <summary>Test cleanup only: unlink junction fixtures (never follow them) and clear
    /// read-only bits, then delete the fixture folder.</summary>
    private static void RemoveFixtureTree(string root)
    {
        foreach (var entry in new DirectoryInfo(root).EnumerateFileSystemInfos("*", new EnumerationOptions
            { RecurseSubdirectories = false, AttributesToSkip = 0 }))
        {
            if ((entry.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                if (entry is DirectoryInfo) Directory.Delete(entry.FullName); else File.Delete(entry.FullName);
                continue;
            }
            if (entry is DirectoryInfo) RemoveFixtureTree(entry.FullName);
            else { File.SetAttributes(entry.FullName, FileAttributes.Normal); File.Delete(entry.FullName); }
        }
        Directory.Delete(root);
    }

    private sealed class FailedSnapshotSource : IGameProcessSource
    {
        public IGameProcessSnapshot Capture() => throw new System.ComponentModel.Win32Exception(5);
        public IGameProcessHandle Open(GameProcessEntry entry) => throw new InvalidOperationException();
    }

    private sealed class ShortBody(byte[] bytes, Action atEof) : MemoryStream(bytes)
    {
        public override bool CanSeek => false;
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            var read = base.Read(buffer.Span);
            if (read == 0) atEof();
            return ValueTask.FromResult(read);
        }
    }

    private sealed class FakeHandler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            send(request, cancellationToken);
    }

    private sealed class PausingBody(byte[] prefix) : Stream
    {
        private bool _sent;
        internal TaskCompletionSource Waiting { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            if (!_sent)
            {
                _sent = true;
                prefix.CopyTo(buffer);
                return prefix.Length;
            }
            Waiting.TrySetResult();
            await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            return 0;
        }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => throw new NotSupportedException();
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}
