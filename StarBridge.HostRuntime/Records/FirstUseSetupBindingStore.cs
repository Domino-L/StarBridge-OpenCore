using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Onboarding;

namespace StarBridge.HostRuntime.Records;

internal sealed class FirstUseSetupBindingStore(string root)
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("StarBridge.first-use-local-records-setup-binding.v1");
    private const int FileLimit = 4096;

    internal static string PathFor(string root, string operationId) =>
        Path.Combine(Path.GetFullPath(root), "gameplay-records-v1", "first-use-setup-bindings",
            Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(operationId))) + ".bin");

    internal FirstUseCompletion Apply(FirstUseCompletion receipt)
    {
        var path = PathFor(root, receipt.OperationId);
        try
        {
            CheckPath(path);
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (file.Length is <= 0 or > FileLimit) throw new InvalidDataException();
            var encoded = new byte[(int)file.Length];
            file.ReadExactly(encoded);
            if (file.ReadByte() != -1) throw new InvalidDataException();
            var encrypted = Convert.FromBase64String(Encoding.UTF8.GetString(encoded));
            var clear = ProtectedData.Unprotect(encrypted, Entropy, DataProtectionScope.CurrentUser);
            try
            {
                using var json = JsonDocument.Parse(clear, new JsonDocumentOptions { MaxDepth = 2 });
                var value = json.RootElement;
                if (value.ValueKind != JsonValueKind.Object || value.EnumerateObject().Count() != 4 ||
                    !value.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
                    !schema.TryGetInt32(out var version) || version != 1 ||
                    !value.TryGetProperty("operationId", out var operation) || operation.ValueKind != JsonValueKind.String ||
                    !LocalFirstUseValidation.Id(operation.GetString()))
                    throw new InvalidDataException();
                if (!value.TryGetProperty("setupOperationId", out var setup) ||
                    setup.ValueKind is not (JsonValueKind.Null or JsonValueKind.String) ||
                    !value.TryGetProperty("setupBindingUnknown", out var unknown) ||
                    unknown.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                    throw new InvalidDataException();
                var setupId = setup.GetString();
                var bindingUnknown = unknown.GetBoolean();
                if (setupId is not null && (bindingUnknown || !LocalFirstUseValidation.Id(setupId) || setupId == operation.GetString()))
                    throw new InvalidDataException();
                if (operation.GetString() != receipt.OperationId) return receipt;
                return receipt with { SetupOperationId = setupId, SetupBindingUnknown = bindingUnknown };
            }
            finally { CryptographicOperations.ZeroMemory(clear); }
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return receipt; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or CryptographicException or
            JsonException or InvalidDataException or FormatException or System.Security.SecurityException)
        {
            return receipt with { SetupBindingUnknown = true };
        }
    }

    // Called under the receipt's writer lease. An earlier receipt retains its own binding
    // even if this save fails, or a checked save restores the earlier receipt.
    internal void Prepare(FirstUseCompletion receipt)
    {
        var path = PathFor(root, receipt.OperationId);
        CheckPath(path);
        if (receipt.SetupOperationId is null && !receipt.SetupBindingUnknown)
        {
            // A caller can retry an operation after its previous receipt commit failed.
            if (Exists(path)) File.Delete(path);
            return;
        }
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var clear = JsonSerializer.SerializeToUtf8Bytes(new
        {
            schemaVersion = 1,
            operationId = receipt.OperationId,
            setupOperationId = receipt.SetupOperationId,
            setupBindingUnknown = receipt.SetupBindingUnknown
        });
        try
        {
            var encrypted = ProtectedData.Protect(clear, Entropy, DataProtectionScope.CurrentUser);
            LocalRecordsStore.AtomicWrite(path, null, writer => writer.Write(Convert.ToBase64String(encrypted)),
                () => CheckPath(path));
        }
        finally { CryptographicOperations.ZeroMemory(clear); }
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
