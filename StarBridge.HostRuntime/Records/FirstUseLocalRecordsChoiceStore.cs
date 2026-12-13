using System.Text.Json;
using StarBridge.HostRuntime.Onboarding;

namespace StarBridge.HostRuntime.Records;

internal enum FirstUseLocalRecordsChoice { Missing, Unconfirmed, On, Off }

internal sealed class FirstUseLocalRecordsChoiceStore(string root)
{
    internal const string FileName = "first-use-local-records-choice.json";
    private readonly string _path = Path.Combine(Path.GetFullPath(root), FileName);
    private string Marker => _path + ".required";
    private readonly FirstUseCompletionStore _completion = new(root);

    internal FirstUseLocalRecordsChoice Read()
    {
        try
        {
            CheckPath(_path);
            try
            {
                using var file = new FileStream(_path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
                if (file.Length is <= 0 or > 256) return FirstUseLocalRecordsChoice.Unconfirmed;
                using var document = JsonDocument.Parse(file);
                var choice = document.RootElement;
                if (choice.ValueKind != JsonValueKind.Object || choice.EnumerateObject().Count() != 3 ||
                    !choice.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                    !version.TryGetInt32(out var schema) || schema != 2 ||
                    !choice.TryGetProperty("completionId", out var id) || id.ValueKind != JsonValueKind.String ||
                    !LocalFirstUseValidation.Id(id.GetString()) ||
                    !choice.TryGetProperty("enabled", out var enabled))
                    return FirstUseLocalRecordsChoice.Unconfirmed;
                var value = enabled.ValueKind switch
                {
                    JsonValueKind.True => FirstUseLocalRecordsChoice.On,
                    JsonValueKind.False => FirstUseLocalRecordsChoice.Off,
                    _ => FirstUseLocalRecordsChoice.Unconfirmed
                };
                if (value == FirstUseLocalRecordsChoice.Unconfirmed) return value;
                var completion = _completion.Read();
                if (completion is { SetupBindingUnknown: true }) return FirstUseLocalRecordsChoice.Unconfirmed;
                return completion?.ConfirmedSetupOperationId == id.GetString()
                    ? value : FirstUseLocalRecordsChoice.Missing;
            }
            catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException)
            {
                // The marker (or a legacy backup) proves a choice existed, without restoring its value.
                CheckPath(Marker);
                CheckPath(_path + ".bak");
                return Exists(Marker) || Exists(_path + ".bak")
                    ? FirstUseLocalRecordsChoice.Unconfirmed : FirstUseLocalRecordsChoice.Missing;
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or LocalFirstUseException or InvalidDataException)
        {
            return FirstUseLocalRecordsChoice.Unconfirmed;
        }
    }

    internal bool HasCompletedSetup(string operationId) =>
        _completion.Read()?.ConfirmedSetupOperationId == operationId;

    internal void Write(bool enabled, string completionId, Func<bool> current)
    {
        var backup = _path + ".bak";
        var lockPath = _path + ".lock";
        CheckPaths();
        Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
        using var lease = new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        CheckPaths();
        if (!Exists(Marker)) LocalRecordsStore.AtomicWrite(Marker, null, writer => writer.Write("1"), BeforeCommit);
        LocalRecordsStore.AtomicWrite(_path, Exists(_path) ? backup : null,
            writer => writer.Write(JsonSerializer.Serialize(new { schemaVersion = 2, enabled, completionId })), BeforeCommit);

        void BeforeCommit()
        {
            CheckPaths();
            if (!current()) throw new LocalFirstUseException("firstUse.context_changed");
        }

        void CheckPaths()
        {
            CheckPath(_path);
            CheckPath(backup);
            CheckPath(Marker);
            CheckPath(lockPath);
        }
    }

    private static void CheckPath(string path)
    {
        for (var node = path; node is not null; node = Path.GetDirectoryName(node))
            if (Exists(node) && File.GetAttributes(node).HasFlag(FileAttributes.ReparsePoint)) throw new IOException();
    }

    private static bool Exists(string path)
    {
        try { _ = File.GetAttributes(path); return true; }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }
}
