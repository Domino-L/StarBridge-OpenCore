namespace StarBridge.HostRuntime.Support;

/// <summary>
/// Size cap for append-only diagnostic logs: at the limit the file becomes
/// "&lt;name&gt;.1" (replacing the previous one) and writing starts fresh, so a
/// log never holds more than two files' worth. Callers already serialize writes.
/// </summary>
internal static class DiagnosticLogRotation
{
    internal const long DefaultLimit = 1024 * 1024;

    internal static void MakeRoom(string path, long limit)
    {
        try
        {
            var file = new FileInfo(path);
            if (!file.Exists || file.Length < limit) return;
            // overwrite replaces an existing .1 in the same step.
            File.Move(path, path + ".1", overwrite: true);
        }
        // Another process holding the file must not cost the caller its line or
        // its result: keep appending and rotate on a later write.
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }
}
