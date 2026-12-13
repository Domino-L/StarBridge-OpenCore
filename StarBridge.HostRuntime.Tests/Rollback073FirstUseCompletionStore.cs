// Frozen 0.7.3 reader from 54df1082 (build 107).
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime.Onboarding.Rollback073;

// A historical display receipt. Never an identity, recording or publication grant.
internal sealed record FirstUseCompletion(
    [property: JsonRequired] long Revision,
    [property: JsonRequired] string OperationId,
    [property: JsonRequired] DateTimeOffset CompletedAt,
    [property: JsonRequired] string Mode,
    [property: JsonRequired] string? ProfileId,
    [property: JsonRequired] string? SourceKey,
    bool LogDeferred = false,
    // Read from the receipt file itself: written by a checked save whose
    // after-commit check has not passed. Never part of the deferred payload.
    [property: JsonIgnore] bool Unconfirmed = false);

internal sealed class Rollback073FirstUseCompletionStore(string root)
{
    private readonly string _directory = Path.Combine(Path.GetFullPath(root), "first-use-completion-v1");
    private readonly string _deferredDirectory = Path.Combine(Path.GetFullPath(root), "first-use-completion-deferred-v1");
    private string StatePath => Path.Combine(_directory, "state.bin");
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("StarBridge.first-use-completion.v1");
    private static readonly byte[] DeferredEntropy = Encoding.UTF8.GetBytes("StarBridge.first-use-completion-deferred.v1");
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    { UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow, PropertyNameCaseInsensitive = false, MaxDepth = 4 };
    // Keep the ordinary payload byte-for-byte equivalent to 0.7.2.1 before DPAPI.
    private sealed record LegacyValue([property: JsonRequired] long Revision,
        [property: JsonRequired] string OperationId, [property: JsonRequired] DateTimeOffset CompletedAt,
        [property: JsonRequired] string Mode, [property: JsonRequired] string ProfileId,
        [property: JsonRequired] string SourceKey);
    private sealed record Document([property: JsonRequired] int SchemaVersion,
        [property: JsonRequired] LegacyValue Value);
    private sealed record DeferredDocument([property: JsonRequired] int SchemaVersion,
        [property: JsonRequired] FirstUseCompletion Value);
    // The only other receipt form: the same value marked `"confirmed": false`,
    // written by a checked save (one with `afterCommit`) before that check
    // passed. Only a receipt in the 0.7.2.1 form above counts as confirmed, so
    // whoever reads this one, at any time and in any process, sees it as
    // unconfirmed, whatever happens to other files.
    private sealed record UnconfirmedDocument([property: JsonRequired] int SchemaVersion,
        [property: JsonRequired] LegacyValue Value, [property: JsonRequired] bool Confirmed);

    internal FirstUseCompletion? Read()
    {
        var value = ReadFile(StatePath, false) ?? ReadFile(Path.Combine(_deferredDirectory, "state.bin"), true);
        ReadProbe?.Invoke(value);
        return value;
    }

    private static FirstUseCompletion? ReadFile(string path, bool deferred)
    {
        try
        {
            Safe(path);
            FileStream stream;
            try { stream = new(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete); }
            catch (FileNotFoundException) { return null; }
            catch (DirectoryNotFoundException) { return null; }
            byte[] encrypted;
            using (var file = stream)
            {
                if (file.Length is <= 0 or > 8192) throw new InvalidDataException();
                encrypted = new byte[(int)file.Length]; file.ReadExactly(encrypted);
                if (file.ReadByte() != -1) throw new InvalidDataException();
            }
            return Parse(encrypted, deferred);
        }
        catch (Exception error) when (StorageError(error))
        { throw new LocalFirstUseException("firstUse.completion_read_failed"); }
    }

    // Decrypts and validates one receipt's bytes; no file access.
    private static FirstUseCompletion Parse(byte[] encrypted, bool deferred)
    {
        if (encrypted.Length is <= 0 or > 8192) throw new InvalidDataException();
        var clear = ProtectedData.Unprotect(encrypted, deferred ? DeferredEntropy : Entropy, DataProtectionScope.CurrentUser);
        try
        {
            if (clear.Length is <= 0 or > 8192) throw new InvalidDataException();
            using var parsed = JsonDocument.Parse(clear, new JsonDocumentOptions { MaxDepth = 4 });
            Unique(parsed.RootElement);
            FirstUseCompletion value;
            if (deferred)
            {
                var document = JsonSerializer.Deserialize<DeferredDocument>(clear, Json);
                if (document is not { SchemaVersion: 1, Value.LogDeferred: true }) throw new InvalidDataException();
                value = document.Value;
            }
            else if (parsed.RootElement.ValueKind == JsonValueKind.Object && parsed.RootElement.TryGetProperty("confirmed", out _))
            {
                var document = JsonSerializer.Deserialize<UnconfirmedDocument>(clear, Json);
                if (document is not { SchemaVersion: 1, Confirmed: false, Value: not null }) throw new InvalidDataException();
                var old = document.Value;
                value = new(old.Revision, old.OperationId, old.CompletedAt, old.Mode, old.ProfileId, old.SourceKey, Unconfirmed: true);
            }
            else
            {
                var document = JsonSerializer.Deserialize<Document>(clear, Json);
                if (document is not { SchemaVersion: 1, Value: not null }) throw new InvalidDataException();
                var old = document.Value;
                value = new(old.Revision, old.OperationId, old.CompletedAt, old.Mode, old.ProfileId, old.SourceKey);
            }
            Validate(value);
            return value;
        }
        finally { CryptographicOperations.ZeroMemory(clear); }
    }

    internal Action<FirstUseCompletion?>? ReadProbe { get; set; }

    private static void Validate(FirstUseCompletion value)
    {
        if (value.Revision <= 0 || value.Revision >= long.MaxValue || !LocalFirstUseValidation.Id(value.OperationId) ||
            value.CompletedAt.Offset != TimeSpan.Zero || value.CompletedAt < DateTimeOffset.UnixEpoch ||
            value.CompletedAt > DateTimeOffset.UtcNow || value.Mode is not ("local" or "online") ||
            (value.LogDeferred
                ? value.Mode != "local" || value.ProfileId is not null || value.SourceKey is not null
                : !LocalFirstUseValidation.Id(value.ProfileId) || !LocalFirstUseValidation.Token(value.SourceKey)))
            throw new InvalidDataException();
    }
    private static bool StorageError(Exception error) => error is IOException or UnauthorizedAccessException or
        CryptographicException or JsonException or NotSupportedException or System.Security.SecurityException;
    private static void Safe(string path)
    {
        for (var node = Path.GetFullPath(path); node is not null; node = Path.GetDirectoryName(node))
        {
            FileAttributes attributes;
            try { attributes = File.GetAttributes(node); }
            catch (FileNotFoundException) { continue; }
            catch (DirectoryNotFoundException) { continue; }
            if (attributes.HasFlag(FileAttributes.ReparsePoint)) throw new IOException();
        }
    }
    private static void Unique(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Object) return;
        var names = new HashSet<string>(StringComparer.Ordinal);
        foreach (var property in value.EnumerateObject())
        { if (!names.Add(property.Name)) throw new JsonException(); Unique(property.Value); }
    }
}
