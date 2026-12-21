using System.Text.RegularExpressions;
using StarBridge.Core.Identity;

namespace StarBridge.Core.Parsing;

/// <summary>Provenance whitelist for automatic confirmation only; leaves general parsing unchanged.</summary>
/// <remarks>
/// Threat model (D771, accepted): the whitelist rejects text other players can
/// inject through chat, but it cannot tell who wrote a line. A local process or
/// the user, who can already write Game.log, could place a well-formed gateway
/// line before the game writes the real one and get that handle confirmed for a
/// device with no profile yet. Accepted because automatic confirmation only
/// stores the handle on this computer and writes nothing to a server, and the
/// real identity appearing later in the same session turns the evidence into a
/// conflict instead of extending the confirmation.
/// </remarks>
public static class LocalGameTrustedIdentity
{
    private const RegexOptions Options = RegexOptions.CultureInvariant;
    private static readonly TimeSpan Timeout = TimeSpan.FromMilliseconds(100);
    private static readonly Regex Gateway = new(
        @"^<[^<>]+Z> \[Notice\] <(?:Expect Incoming Connection|Channel Created)> ", Options, Timeout);
    private static readonly Regex Nickname = new("""\bnickname="(?<value>[^"\r\n]+)"(?=\s|$)""", Options, Timeout);
    private static readonly Regex PlayerId = new(@"\bplayerGEID=(?<value>[0-9]+)(?=\s|$)", Options, Timeout);
    private static readonly Regex NicknameMarker = new(@"\bnickname\b", Options, Timeout);
    private static readonly Regex PlayerIdMarker = new(@"\bplayerGEID\b", Options, Timeout);
    private static readonly Regex Login = new(
        @"^<[^<>]+Z> \[Notice\] <AccountLoginCharacterStatus_Character> Character: .* - geid (?<id>[0-9]+)(?= -).* - name (?<name>[^\r\n]+?) - state STATE_CURRENT \[Team_GameServices\]\[Login\]\s*$",
        Options, Timeout);

    public static bool TryGateway(string line, DateTimeOffset now, out LocalGameIdentityRecord? record)
    {
        record = null;
        if (!SafeLine(line) || !LocalGameIdentityLine.TryTimestamp(line, now, out var at, out var resolution)) return false;
        try
        {
            if (!Gateway.IsMatch(line) || !line.TrimEnd().EndsWith("[Team_Network][Network][Gateway]", StringComparison.Ordinal) ||
                NicknameMarker.Matches(line).Count != 1 || PlayerIdMarker.Matches(line).Count != 1) return false;
            var name = Nickname.Match(line);
            var id = PlayerId.Match(line);
            if (!name.Success || !id.Success || !IdentityBindingPolicy.IsValidGameName(name.Groups["value"].Value)) return false;
            record = new(name.Groups["value"].Value, NormalizeId(id.Groups["value"].Value), at) { ResolutionTicks = resolution };
            return true;
        }
        catch (RegexMatchTimeoutException) { return false; }
    }

    public static bool TryLogin(string line, DateTimeOffset now, out LocalGameIdentityRecord? record)
    {
        record = null;
        if (!SafeLine(line) || !LocalGameIdentityLine.TryTimestamp(line, now, out var at, out var resolution)) return false;
        try
        {
            var match = Login.Match(line);
            if (!match.Success || !IdentityBindingPolicy.IsValidGameName(match.Groups["name"].Value)) return false;
            record = new(match.Groups["name"].Value, NormalizeId(match.Groups["id"].Value), at) { ResolutionTicks = resolution };
            return true;
        }
        catch (RegexMatchTimeoutException) { return false; }
    }

    private static bool SafeLine(string line) => line.Length <= 65536 &&
        !line.Any(c => char.IsControl(c) && c != '\t');
    private static string NormalizeId(string id) => id.TrimStart('0') is { Length: > 0 } value ? value : "0";
}
