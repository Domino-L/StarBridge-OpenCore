using System.Text;

namespace StarBridge.HostRuntime.Presence;

// The offset includes the BOM and delimiters. The fingerprint covers line contents.
internal static class GameplayLogLine
{
    internal const int MaximumDetailedBytes = 65536;
    private static readonly UTF8Encoding Strict = new(false, true);

    internal static bool IsEnd(byte value) => value is (byte)'\r' or (byte)'\n';

    internal static bool SkipLfAfterCr(byte value, ref bool afterCr)
    {
        var skip = afterCr && value == (byte)'\n';
        afterCr = value == (byte)'\r';
        return skip;
    }

    internal static ReadOnlySpan<byte> Content(ReadOnlySpan<byte> bytes, long start) =>
        start == 0 && bytes.StartsWith("\uFEFF"u8) ? bytes[3..] : bytes;

    internal static bool TryDecode(ReadOnlySpan<byte> bytes, out string line)
    {
        try { line = Strict.GetString(bytes); return true; }
        catch (DecoderFallbackException) { line = ""; return false; }
    }
}
