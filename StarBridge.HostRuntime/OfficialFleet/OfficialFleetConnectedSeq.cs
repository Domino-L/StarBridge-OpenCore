using System.Globalization;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

// Contract rev3 "ordering": seq = Unix ms x 1000 + a counter within that ms,
// strictly greater than every seq this account sent from this computer; when
// the clock went back, last + 1. The last seq is kept per account in a file
// named by the owner hash only, holding only the number, written atomically.
internal sealed class OfficialFleetConnectedSeq(string? directory, TimeProvider? clock = null)
{
    internal const long Maximum = 9007199254740991;
    internal const string DirectoryName = "official-fleet-connected-v1";
    private readonly TimeProvider _clock = clock ?? TimeProvider.System;
    private readonly Dictionary<string, long> _last = new(StringComparer.Ordinal);
    private readonly object _gate = new();

    internal static OfficialFleetConnectedSeq ForDataRoot(string? dataRoot, TimeProvider? clock = null) =>
        new(dataRoot is null ? null : Path.Combine(Path.GetFullPath(dataRoot), DirectoryName), clock);

    internal static bool IsSeq(long value) => value is >= 1 and <= Maximum;

    internal long Next(BridgeAccountContext owner)
    {
        var hash = Privacy.LocalPrivacyStore.OwnerHash(owner);
        lock (_gate)
        {
            if (!_last.TryGetValue(hash, out var last)) last = Read(hash);
            var now = _clock.GetUtcNow().ToUnixTimeMilliseconds() * 1000;
            var next = now > last ? now : last + 1;
            if (!IsSeq(next)) next = Math.Clamp(next, 1, Maximum);
            _last[hash] = next;
            Write(hash, next);
            return next;
        }
    }

    internal string? PathFor(BridgeAccountContext owner) =>
        directory is null ? null : Path.Combine(directory, Privacy.LocalPrivacyStore.OwnerHash(owner) + ".seq");

    private long Read(string hash)
    {
        if (directory is null) return 0;
        try
        {
            var text = File.ReadAllText(Path.Combine(directory, hash + ".seq")).Trim();
            return text.Length is > 0 and <= 16 && text.All(char.IsAsciiDigit) &&
                long.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out var value) && IsSeq(value) ? value : 0;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return 0; } // Falls back to the time.
    }

    private void Write(string hash, long value)
    {
        if (directory is null) return;
        string? temporary = null;
        try
        {
            Directory.CreateDirectory(directory);
            var path = Path.Combine(directory, hash + ".seq");
            temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            File.WriteAllText(temporary, value.ToString(CultureInfo.InvariantCulture));
            File.Move(temporary, path, overwrite: true);
            temporary = null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { /* Memory stays monotonic. */ }
        finally
        {
            if (temporary is not null) try { File.Delete(temporary); } catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        }
    }
}
