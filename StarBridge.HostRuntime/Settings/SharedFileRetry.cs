namespace StarBridge.HostRuntime.Settings;

/// <summary>
/// Waits out another program that holds a settings file for a moment (a scanner, a sync
/// client, our own reader). Anything else, such as missing rights, is reported at once.
/// </summary>
internal static class SharedFileRetry
{
    private const int Attempts = 3;
    private const int SharingViolation = unchecked((int)0x80070020);
    private const int LockViolation = unchecked((int)0x80070021);
    // One change can read, migrate and save: three calls wait at most half a second together.
    private static readonly TimeSpan Wait = TimeSpan.FromMilliseconds(80);
    internal static TimeSpan LongestWait => Wait * (Attempts - 1);

    /// <param name="replaced">The file being replaced. Windows reports an occupied target as "access denied".</param>
    internal static T Run<T>(Func<T> action, string? replaced = null)
    {
        var triedFree = false;
        for (var attempt = 1; ; attempt++)
        {
            try { return action(); }
            catch (IOException exception) when (attempt < Attempts && Held(exception)) { }
            catch (UnauthorizedAccessException) when (attempt < Attempts && replaced is not null)
            {
                // A brief reader may already be gone when we look: that earns one more try, a real refusal no wait.
                if (!InUse(replaced))
                {
                    if (triedFree) throw;
                    triedFree = true;
                    continue;
                }
            }
            Thread.Sleep(Wait);
        }
    }

    private static bool Held(IOException exception) => exception.HResult is SharingViolation or LockViolation;

    private static bool InUse(string path)
    {
        try
        {
            using var probe = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.None);
            return false;
        }
        catch (IOException exception) { return Held(exception); }
        catch (UnauthorizedAccessException) { return false; }
    }
}
