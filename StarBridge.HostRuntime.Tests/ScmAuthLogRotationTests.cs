using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Auth;

internal static class ScmAuthLogRotationTests
{
    internal static readonly (string Name, Func<Task> Test)[] Cases = [
        ("AUTHLOG-ROTATE keeps two generations at UTF-8 byte boundaries", Rotation),
        ("AUTHLOG-ROTATE keeps only complete lines from oversized logs", Oversized),
        ("AUTHLOG-ROTATE tolerates exclusive access and resumes", Locked),
        ("AUTHLOG-ROTATE refuses linked directories and log destinations", ReparsePoints)
    ];

    private const int Limit = 200;
    private static string Log(string suffix = "") =>
        Path.Combine(HostDataRoot.CurrentRoot, $"scm-auth-diagnostics{suffix}.log");
    private static void Write(string detail, int limit = Limit) =>
        ScmAuthDiagnostics.Write("rotate", "write", "ok", detail, limit);
    private static void Check(bool condition, string label)
    {
        if (!condition) throw new InvalidOperationException(label);
    }

    private static Task InTemp(Action<string> run)
    {
        var root = Directory.CreateTempSubdirectory("sb-auth-rotate-");
        using var scope = HostDataRoot.PushPreparedTestRoot(root.FullName);
        try { run(root.FullName); }
        finally { root.Delete(true); }
        return Task.CompletedTask;
    }

    private static Task Rotation() => InTemp(root =>
    {
        Write("首");
        var lineBytes = (int)new FileInfo(Log()).Length;
        Write("次", 2 * lineBytes);
        Check(new FileInfo(Log()).Length == 2 * lineBytes && !File.Exists(Log(".1")), "exact fit");
        var previous = File.ReadAllText(Log());
        string? older = null;
        foreach (var detail in new[] { "甲", "乙", "丙" })
        {
            Write(detail, 2 * lineBytes - 1);
            Check(File.ReadAllText(Log(".1")) == previous, "latest backup");
            if (older != null) Check(File.ReadAllText(Log(".2")) == older, "second backup");
            Check(Directory.GetFiles(root).Length == (older == null ? 2 : 3), "generation count");
            Check(File.ReadAllLines(Log()).Single().EndsWith("outcome=ok " + detail), "fresh current log");
            older = previous;
            previous = File.ReadAllText(Log());
        }
    });

    private static Task Oversized() => InTemp(root =>
    {
        var complete = string.Concat(Enumerable.Repeat("last complete line\r\n", 9));
        File.WriteAllText(Log(), new string('x', 318) + "\r\n" + complete);
        Check(new FileInfo(Log()).Length == 5 * Limit / 2, "scaled 20 MiB input");
        Write("next");
        Check(File.ReadAllText(Log(".1")) == complete, "discard partial first line");
        Check(File.ReadAllLines(Log()).Single().EndsWith(" next"), "new line after trim");
        Check(Directory.GetFiles(root).Length == 2, "no temporary file");
    });

    private static Task Locked() => InTemp(root =>
    {
        Write("before");
        var original = File.ReadAllText(Log());
        using (File.Open(Log(), FileMode.Open, FileAccess.ReadWrite, FileShare.None)) Write("blocked");
        Check(File.ReadAllText(Log()) == original, "locked file untouched");
        Write("after");
        Check(File.ReadAllLines(Log()).Last().EndsWith(" after"), "resumed");
    });

    private static Task ReparsePoints() => InTemp(root =>
    {
        var target = Directory.CreateDirectory(Path.Combine(root, "target")).FullName;
        var alias = Path.Combine(root, "alias");
        CommunityReadJournalRotationTests.CreateJunction(alias, target);
        try
        {
            using var scope = HostDataRoot.PushPreparedTestRoot(alias);
            Write("blocked");
            Check(!Directory.EnumerateFileSystemEntries(target).Any(), "linked data directory");
        }
        finally { Directory.Delete(alias); }

        var evidence = Path.Combine(target, "evidence.txt");
        File.WriteAllText(evidence, "untouched");
        foreach (var suffix in new[] { "", ".1", ".2" })
        {
            var link = Log(suffix);
            var fileLink = CommunityReadJournalRotationTests.CreateLink(link, evidence, target);
            try
            {
                if (suffix != "") File.WriteAllText(Log(), new string('x', Limit));
                Write("blocked");
                Check(File.GetAttributes(link).HasFlag(FileAttributes.ReparsePoint), "link preserved");
                Check(File.ReadAllText(evidence) == "untouched", "target preserved");
                if (suffix != "") Check(new FileInfo(Log()).Length == Limit, "rotation blocked");
            }
            finally { if (fileLink) File.Delete(link); else Directory.Delete(link); }
        }
    });
}
