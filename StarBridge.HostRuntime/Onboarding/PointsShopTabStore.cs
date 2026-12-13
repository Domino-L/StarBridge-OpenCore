using System.Text.Json;
using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime.Onboarding;

internal sealed record PointsShopTabDocument(
    [property: JsonPropertyName("schemaVersion")] int SchemaVersion,
    [property: JsonPropertyName("tab"), JsonIgnore(Condition = JsonIgnoreCondition.Never)] string? Tab);

/// <summary>
/// The points shop's last tab, one file per profile under its own folder.
/// A separate file on purpose: 0.7.3 readers of existing settings never see it.
/// </summary>
internal sealed class PointsShopTabStore
{
    internal const int MaxBytes = 1024;
    internal static readonly string[] Tabs = ["mine", "discount", "visor", "chatBubble", "slot", "celebration", "small"];
    private readonly string _directory;
    private readonly GuideStateStore _paths;

    internal PointsShopTabStore(string root)
    {
        _directory = Path.Combine(Path.GetFullPath(root), "points-shop-tab-v1");
        _paths = new GuideStateStore(root);
    }

    // Same profile hashing as guide state; only the folder differs.
    internal string TabPath(string profile) => Path.Combine(_directory, Path.GetFileName(_paths.StatePath(profile)));
    internal static bool ValidTab(string? tab) => tab is null || Tabs.Contains(tab, StringComparer.Ordinal);
    internal static void Invalid() => throw new LocalFirstUseException("points.shopTab.invalid_request");

    internal string? Read(string profile)
    {
        try
        {
            var path = TabPath(profile); Safe(path);
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (file.Length is <= 0 or > MaxBytes) return null;
            var bytes = new byte[(int)file.Length]; file.ReadExactly(bytes);
            if (file.ReadByte() != -1) return null;
            using var parsed = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 8 });
            var node = parsed.RootElement;
            if (node.ValueKind != JsonValueKind.Object) return null;
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var p in node.EnumerateObject()) if (!names.Add(p.Name)) return null;
            if (!node.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                !version.TryGetInt32(out var schema) || schema != 1) return null;
            if (!node.TryGetProperty("tab", out var tab) || tab.ValueKind != JsonValueKind.String) return null;
            var value = tab.GetString();
            return value is not null && ValidTab(value) ? value : null;
        }
        catch (Exception e) when (e is JsonException or IOException or NotSupportedException or UnauthorizedAccessException)
        { return null; }
    }

    internal string? Write(string profile, string? tab, Func<bool> current)
    {
        // Invalid values create no directory, lock or file.
        if (!ValidTab(tab)) Invalid();
        var path = TabPath(profile); Safe(path); Safe(path + ".lock");
        if (!current()) throw new LocalFirstUseException("points.shopTab.context_changed");
        Directory.CreateDirectory(_directory);
        using var lease = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new PointsShopTabDocument(1, tab));
        if (bytes.Length > MaxBytes) Invalid();
        var temporary = Path.Combine(_directory, Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            { file.Write(bytes); file.Flush(true); }
            Safe(path);
            if (!current()) throw new LocalFirstUseException("points.shopTab.context_changed");
            if (File.Exists(path)) File.Replace(temporary, path, null); else File.Move(temporary, path);
            return tab;
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }

    private static void Safe(string path)
    {
        for (string? node = Path.GetFullPath(path); node is not null; node = Path.GetDirectoryName(node))
        {
            try { if (File.GetAttributes(node).HasFlag(FileAttributes.ReparsePoint)) throw new IOException(); }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }
}
