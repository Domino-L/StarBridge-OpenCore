using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

internal sealed class SharingDefaultsStore(string root)
{
    private readonly string _directory = Path.Combine(Path.GetFullPath(root), "sharing-defaults-v1");
    internal bool PriorInstallation { get; } = LocalPrivacyStore.HasPriorInstallation(root);

    internal sealed record Lane(Guid Operation, bool Complete = false, bool Applied = false);
    internal sealed record Receipt(bool PriorInstallation, Lane? Friend = null, Lane? Events = null, bool Seen = false,
        bool CommunityHangarComplete = false, string[]? OfficialHangarComplete = null,
        bool HangarApplied = false, bool HangarSeen = false,
        bool HangarCommunityApplied = false, bool HangarOfficialApplied = false)
    {
        internal bool NoticeFriend => PriorInstallation && !Seen && Friend?.Applied == true;
        internal bool NoticeEvents => PriorInstallation && !Seen && Events?.Applied == true;
        internal bool NoticeHangar => HangarApplied && !HangarSeen;
        // R1 P2-2: the notice names only the scopes actually written ("both" when unknown).
        internal string HangarNoticeScope => HangarCommunityApplied == HangarOfficialApplied ? "both"
            : HangarCommunityApplied ? "community" : "official";
    }

    private string PathFor(BridgeAccountContext owner) =>
        Path.Combine(_directory, LocalPrivacyStore.OwnerHash(owner) + ".json");

    private void CheckDirectories()
    {
        for (var directory = new DirectoryInfo(_directory); directory is not null; directory = directory.Parent)
            LocalPrivacyStore.CheckPath(directory.FullName, directory: true);
    }

    internal FileStream Lock(BridgeAccountContext owner)
    {
        var path = PathFor(owner) + ".lock";
        CheckDirectories();
        Directory.CreateDirectory(_directory);
        CheckDirectories();
        LocalPrivacyStore.CheckPath(path, directory: false);
        return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    internal Receipt Read(BridgeAccountContext owner)
    {
        var path = PathFor(owner);
        CheckDirectories();
        if (!LocalPrivacyStore.CheckPath(path, directory: false)) return new(PriorInstallation);
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
        if (stream.Length is <= 0 or > 32768) throw new IOException("Invalid sharing defaults receipt.");
        return JsonSerializer.Deserialize<Receipt>(stream, LocalPrivacyStore.Json)
            ?? throw new IOException("Invalid sharing defaults receipt.");
    }

    internal void Write(BridgeAccountContext owner, Receipt receipt, Func<bool> current)
    {
        var path = PathFor(owner);
        CheckDirectories();
        Directory.CreateDirectory(_directory);
        var temporary = Path.Combine(_directory, $".sharing-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None,
                4096, FileOptions.WriteThrough))
            {
                JsonSerializer.Serialize(file, receipt, LocalPrivacyStore.Json);
                file.Flush(true);
            }
            CheckDirectories();
            LocalPrivacyStore.CheckPath(path, directory: false);
            if (!current() || !StoreFileCommit.Replace(temporary, path, current, "Sharing defaults receipt could not be saved."))
                throw new OperationCanceledException();
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }
}
