internal static class OldFeedbackGroupTests
{
    private const string OldGroup = "5342" + "68220";

    internal static Task Verify()
    {
        var root = RepositoryRoot();
        var matches = new List<string>();
        foreach (var file in ProductFiles(root))
        {
            var lineNumber = 0;
            foreach (var line in File.ReadLines(file))
            {
                lineNumber++;
                if (line.Contains(OldGroup, StringComparison.Ordinal))
                    matches.Add($"{Path.GetRelativePath(root, file)}:{lineNumber}");
            }
        }

        if (matches.Count != 0)
            throw new InvalidOperationException("Unexpected feedback group in " + string.Join(", ", matches));
        return Task.CompletedTask;
    }

    private static IEnumerable<string> ProductFiles(string root)
    {
        foreach (var folder in new[] { "release-notes", "StarBridge.Flutter/lib", "StarBridge.Web" })
        {
            foreach (var file in ScanRoot(root, folder))
                if (Path.GetExtension(file).ToLowerInvariant() is not (".ico" or ".png"))
                    yield return file;
        }

        // The Host also embeds release-notes/catalog.json, scanned above at its source.
        foreach (var file in ScanRoot(root, "StarBridge.HostRuntime"))
            if (Path.GetExtension(file).ToLowerInvariant() is ".cs" or ".csproj" or ".resx" or
                ".json" or ".xml" or ".tsv" or ".txt")
                yield return file;

        // installer/{StarBridge,StarBridge.Flutter,InstallerCustomMessages,FlutterDataCleanup,
        // FlutterDataEntries,FlutterDataRootPolicy}.iss and installer/languages/Chinese{Simplified,Traditional}.isl.
        // Discover new scripts and translations alongside installer/frontend/assets/NOTICE*.txt.
        foreach (var file in ScanRoot(root, "installer"))
            if (Path.GetExtension(file).ToLowerInvariant() is ".iss" or ".isl" ||
                Path.GetFileName(file).StartsWith("NOTICE.", StringComparison.OrdinalIgnoreCase) &&
                file.EndsWith(".txt", StringComparison.OrdinalIgnoreCase))
                yield return file;
    }

    private static IEnumerable<string> ScanRoot(string root, string folder)
    {
        var directory = Path.Combine(root, folder);
        try { _ = File.GetAttributes(directory); }
        catch (IOException error) when (error is FileNotFoundException or DirectoryNotFoundException)
        {
            new RestrictedSampleAbsentException(folder, "source").Report("Old feedback group is absent from product text");
            return [];
        }
        return SourceFiles(directory);
    }

    private static IEnumerable<string> SourceFiles(string directory)
    {
        foreach (var entry in new DirectoryInfo(directory).EnumerateFileSystemInfos())
        {
            if (entry.Attributes.HasFlag(FileAttributes.ReparsePoint))
                continue;
            if (entry is DirectoryInfo child)
            {
                if (child.Name.ToLowerInvariant() is "bin" or "obj" or "node_modules")
                    continue;
                foreach (var file in SourceFiles(child.FullName))
                    yield return file;
            }
            else if (entry is FileInfo file)
            {
                var name = file.Name.ToLowerInvariant();
                var extension = file.Extension.ToLowerInvariant();
                if (name.Contains(".env") || name.StartsWith("application-", StringComparison.Ordinal) &&
                    extension is ".yaml" or ".yml")
                    continue;
                if (extension is not (".cs" or ".dart") && (name.Contains("secret") || name.Contains("credential")))
                    continue;
                yield return file.FullName;
            }
        }
    }

    private static string RepositoryRoot()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir != null; dir = dir.Parent)
            if (File.Exists(Path.Combine(dir.FullName, "StarBridge.sln")))
                return dir.FullName;
        throw new DirectoryNotFoundException("Could not locate StarBridge.sln.");
    }
}
