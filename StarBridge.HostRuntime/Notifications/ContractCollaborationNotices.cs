using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Notifications;

internal sealed record ContractCollaborationNotice(string Kind, DateTimeOffset CreatedAt,
    string? ContractTitle, int Count, string DisplayName,
    double? ElapsedSeconds = null, bool Joined = false, double? PreviousSeconds = null);

internal sealed partial class ContractCollaborationNotices(string dataRoot, TimeProvider? time = null)
{
    internal const string Accepted = "ContractShareAccepted";
    internal const string Left = "ContractShareLeft";
    internal const string Anonymous = "一名队友";
    internal const int MaximumCount = 200;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly Regex Identifiers = new(
        @"(?i)\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b|[0-9]{6,}",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
    private readonly object _gate = new();
    private readonly TimeProvider _time = time ?? TimeProvider.System;

    internal static string? Clean(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var clean = Identifiers.Replace(new string(text.Where(c => !char.IsControl(c)).ToArray()), "").Trim();
        return clean.Length == 0 ? null : clean[..Math.Min(clean.Length, 180)];
    }

    internal string FileFor(BridgeAccountContext owner)
    {
        if (!owner.IsComplete) throw new InvalidDataException();
        var key = Convert.ToHexString(SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new[] { owner.Environment, owner.Authority, owner.Subject })));
        return Path.Combine(dataRoot, "contract-collaboration-v1", key, "notices.json");
    }

    internal ContractCollaborationNotice[] Read(BridgeAccountContext owner)
    {
        lock (_gate) return Retained(ReadFile(FileFor(owner)));
    }

    internal ContractCollaborationNotice? Save(BridgeAccountContext owner, ContractCollaborationNotice row,
        Func<bool> current, ContractCollaborationNotice? previous = null) => Change(owner, current, rows =>
    {
        if (previous is not null)
        {
            var index = rows.IndexOf(previous);
            if (index < 0) return null;
            return rows[index] = row with { CreatedAt = previous.CreatedAt };
        }
        while (rows.Any(existing => existing.CreatedAt == row.CreatedAt))
            row = row with { CreatedAt = row.CreatedAt.AddTicks(1) };
        rows.Add(row);
        return row;
    });

    internal void Remove(BridgeAccountContext owner, ContractCollaborationNotice row, Func<bool> current) =>
        Change(owner, current, rows => rows.Remove(row) ? row : null);

    internal void UpdateName(BridgeAccountContext owner, ContractCollaborationNotice row, string name, Func<bool> current) =>
        Change(owner, current, rows =>
        {
            var index = rows.IndexOf(row);
            if (index < 0) return null;
            return rows[index] = row with { DisplayName = name };
        });

    private ContractCollaborationNotice? Change(BridgeAccountContext owner, Func<bool> current,
        Func<List<ContractCollaborationNotice>, ContractCollaborationNotice?> edit)
    {
        lock (_gate)
        {
            if (!current()) return null;
            var path = FileFor(owner);
            var directory = Path.GetDirectoryName(path)!;
            Directory.CreateDirectory(directory);
            using var lease = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite,
                FileShare.None, 1, FileOptions.DeleteOnClose);
            // A malformed or inaccessible existing file aborts this write.
            var rows = Retained(ReadFile(path)).ToList();
            var result = edit(rows);
            if (result is null || !current()) return null;
            var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    JsonSerializer.Serialize(stream, Retained(rows), Json);
                    stream.Flush(flushToDisk: true);
                }
                if (!current()) return null;
                if (File.Exists(path)) File.Replace(temporary, path, null);
                else File.Move(temporary, path);
                return result;
            }
            finally { File.Delete(temporary); }
        }
    }

    private ContractCollaborationNotice[] Retained(IEnumerable<ContractCollaborationNotice> rows) =>
        rows.Where(row => row.CreatedAt >= _time.GetUtcNow().AddDays(-30))
            .OrderByDescending(row => row.CreatedAt).Take(MaximumCount).ToArray();

    private static ContractCollaborationNotice[] ReadFile(string path)
    {
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (stream.Length > 512 * 1024) throw new InvalidDataException();
            var rows = JsonSerializer.Deserialize<ContractCollaborationNotice[]>(stream, Json);
            if (rows is null || rows.Length > MaximumCount || rows.Any(row => row is null ||
                    !(row.Kind is Accepted or Left || IsOutcome(row.Kind)) ||
                    row.Count <= 0 || row.CreatedAt == default || !ValidTiming(row) ||
                    string.IsNullOrWhiteSpace(row.DisplayName) || row.DisplayName != Clean(row.DisplayName) ||
                    row.ContractTitle != Clean(row.ContractTitle)))
                throw new InvalidDataException();
            return rows;
        }
        catch (FileNotFoundException) { return []; }
        catch (DirectoryNotFoundException) { return []; }
    }

    internal static (string Title, string Detail) Copy(string kind, string? contract, int count,
        string? name, string language)
    {
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var traditional = language is "zh-TW" or "zh-Hant" or "zh-HK";
        var recognized = name is not (null or Anonymous);
        var title = (zh, traditional, count == 1, recognized) switch
        {
            (_, _, true, true) => name!,
            (true, _, false, true) => $"{name} 等 {count} 人",
            (true, _, true, false) => Anonymous,
            (true, _, false, false) => $"{count} 名队友",
            (false, _, false, true) => count == 2 ? $"{name} and one other" : $"{name} and {count - 1} others",
            (false, _, true, false) => "A teammate",
            _ => $"{count} teammates"
        };
        if (traditional && !recognized) title = title.Replace("队", "隊", StringComparison.Ordinal);
        var action = (traditional, zh, kind == Accepted) switch
        {
            (true, _, true) => "接受了你共享的合約",
            (true, _, false) => "離開了合約",
            (_, true, true) => "接受了你共享的合约",
            (_, true, false) => "离开了合约",
            (_, _, true) => "accepted your shared contract",
            _ => "left the contract"
        };
        return (title, action + " · " + (contract ?? (traditional ? "一份合約" : zh ? "一份合约" : "a contract")));
    }
}
