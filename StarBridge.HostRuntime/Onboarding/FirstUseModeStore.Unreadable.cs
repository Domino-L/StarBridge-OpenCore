using System.Globalization;

namespace StarBridge.HostRuntime.Onboarding;

internal sealed partial class FirstUseModeStore
{
    internal Action? BeforeQuarantineLock { get; set; }
    internal Action? QuarantineReadLocked { get; set; }
    private const string RecoveryConsumed = "recovery-consumed.v1";
    // A preserved quarantine is negative intent evidence. Until manual sign-in
    // writes a new mode, cold starts must stay signed out, including after a crash.
    internal bool HasUnreadableHistory
    {
        get
        {
            return _futureStateUnavailable || PendingUnreadableArchives().Any();
        }
    }

    private IEnumerable<string> PendingUnreadableArchives()
    {
        var parent = Path.GetDirectoryName(_directory)!;
        Safe(parent);
        if (!Directory.Exists(parent)) yield break;
        foreach (var path in Directory.EnumerateDirectories(parent, "first-use-mode-v1.unreadable-*"))
        {
            Safe(path);
            if (!DateTime.TryParseExact(Path.GetFileName(path)["first-use-mode-v1.unreadable-".Length..],
                "yyyyMMddHHmmss", CultureInfo.InvariantCulture, DateTimeStyles.None, out _)) continue;
            var marker = Path.Combine(path, RecoveryConsumed);
            Safe(marker);
            var pending = false;
            try { _ = File.GetAttributes(marker); }
            catch (FileNotFoundException) { pending = true; }
            catch (DirectoryNotFoundException) { throw new IOException(); }
            if (pending) yield return path;
        }
    }

    private void ConsumeUnreadableHistory()
    {
        foreach (var archive in PendingUnreadableArchives().ToArray())
        {
            using var marker = new FileStream(Path.Combine(archive, RecoveryConsumed), FileMode.CreateNew,
                FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough);
            marker.WriteByte(1);
            marker.Flush(true);
        }
    }

    internal bool QuarantineUnreadable(string reason)
    {
        if (reason is not ("decrypt" or "format" or "schema")) return false;
        try
        {
            BeforeQuarantineLock?.Invoke();
            Safe(MutationLockPath); Safe(StatePath + ".lock");
            using var mutation = new FileStream(MutationLockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            // Both writer leases protect the re-read. Release the inner lease
            // before moving on Windows; the outer lease still excludes writers.
            using (var lease = new FileStream(StatePath + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                QuarantineReadLocked?.Invoke();
                try { _ = Read(); return false; }
                catch (LocalFirstUseException failure) when (failure.UnreadableModeReason == reason) { }
            }
            var destination = _directory + ".unreadable-" + _time.GetUtcNow().UtcDateTime.ToString("yyyyMMddHHmmss", CultureInfo.InvariantCulture);
            Safe(_directory); Safe(destination);
            Directory.Move(_directory, destination); // Never overwrite or delete evidence.
            Support.IdentityGateJournal.Event("first-use-mode-unreadable", reason);
            return true;
        }
        catch (LocalFirstUseException) { return false; }
        catch (Exception error) when (StorageError(error)) { return false; }
    }

    internal FirstUseModeChoice SaveRecoveredSignIn(FirstUseModeChoice previous, Func<bool> current) =>
        SaveCore(previous.Revision, Guid.NewGuid().ToString("N"), "online", current,
            finalCommit: (_, write) => write(), recoveredSignIn: true);
}
