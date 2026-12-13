using System.Globalization;

namespace StarBridge.HostRuntime.Onboarding;

internal sealed partial class LocalFirstUseStore
{
    private const string BackupTimestamp = "yyyyMMdd'T'HHmmssfffffff'Z'";

    internal bool ResetLogSources(long revision, string operationId, Func<bool> current)
    {
        var succeeded = false;
        var deferredPending = false;
        try
        {
            var result = WriteCore(revision, operationId, current, change: null);
            succeeded = true;
            deferredPending = result.DeferredPending;
            return result.StatisticsChoiceCleared;
        }
        finally { FirstUseIdentityDiagnostics.NoteStateReset(succeeded, deferredPending); }
    }

    private static (LocalFirstUseSnapshot Snapshot, bool StatisticsChoiceCleared) ResetSnapshot(LocalFirstUseSnapshot next)
    {
        // The current snapshot can be read against its original SavedAt. A
        // normal write would validate those same records against today's clock.
        try { LocalFirstUseValidation.Check(next); }
        catch (LocalFirstUseException error) when (error.Code == "firstUse.invalid_state")
        {
            var now = next.SavedAt!.Value;
            var cleared = next with
            {
                Profiles = next.Profiles.Select(profile => profile.ConfirmedAt > now
                    ? profile with { ConfirmedAt = now } : profile).ToArray(),
                Sources = [],
                SelectedSourceKey = null,
                ActiveProfileId = null,
                Progress = null,
                LogSetupPending = false,
                LogDeferred = false
            };
            try { LocalFirstUseValidation.Check(cleared); }
            catch (LocalFirstUseException invalid) when (invalid.ValidationRule == "deferred_statistics")
            { return (cleared with { DeferredStatisticsAllowed = null }, true); }
            return (cleared, false);
        }
        throw new LocalFirstUseException("firstUse.invalid_request");
    }

    private void BackupLogSources(DateTimeOffset now)
    {
        Safe(StatePath);
        string backup;
        do
        {
            backup = StatePath + "." + now.ToString(BackupTimestamp, CultureInfo.InvariantCulture) + ".bak";
            Safe(backup);
            now = now.AddTicks(1);
        } while (File.Exists(backup));
        const string prefix = "state.bin.";
        const string suffix = ".bak";
        var older = Directory.EnumerateFiles(_directory, prefix + "*" + suffix)
            .Where(path => Path.GetFileName(path) is var name &&
                name.StartsWith(prefix, StringComparison.Ordinal) && name.EndsWith(suffix, StringComparison.Ordinal) &&
                DateTimeOffset.TryParseExact(name[prefix.Length..^suffix.Length], BackupTimestamp,
                    CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out _))
            .OrderByDescending(path => path, StringComparer.Ordinal)
            .Skip(2).ToArray();
        foreach (var path in older)
        {
            Safe(path);
            File.Delete(path);
        }

        var temporary = Path.Combine(_directory, Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            File.Copy(StatePath, temporary, overwrite: false);
            Safe(backup);
            Safe(temporary);
            File.Move(temporary, backup);
        }
        finally { try { File.Delete(temporary); } catch (Exception error) when (StorageError(error)) { } }
    }
}
