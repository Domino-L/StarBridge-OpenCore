using StarBridge.Core.Parsing;

namespace StarBridge.Core.Tests;

internal static class LocalGameTrustedIdentityTests
{
    private static readonly DateTimeOffset Now = new(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);
    private const string Stamp = "<2026-01-01T11:59:00.000Z>";
    private const string Fields = "session=S node_id=N nickname=\"Pilot-Example\" playerGEID=000100";
    private const string Tail = "[Team_Network][Network][Gateway]";
    private const string Gateway = Stamp + " [Notice] <Expect Incoming Connection> " + Fields + " " + Tail;
    private const string Login = Stamp + " [Notice] <AccountLoginCharacterStatus_Character> Character: " +
        "createdAt 0 - updatedAt 0 - geid 000100 - accountId 0 - name Pilot-Example - state STATE_CURRENT [Team_GameServices][Login]";

    internal static void RunAll()
    {
        foreach (var line in new[] { Gateway, Gateway + " \t", Gateway.Replace("Expect Incoming Connection", "Channel Created") })
            Require(LocalGameTrustedIdentity.TryGateway(line, Now, out var record) &&
                record is { Handle: "Pilot-Example", PlayerId: "100", ResolutionTicks: 10000 },
                "Only approved gateway events with canonical timestamps provide normalized identity.");
        foreach (var line in new[] {
            Gateway.Replace("[Notice]", "[Warning]"), Gateway.Replace("[Gateway]", ""),
            Gateway.Replace("[Notice] <", "[Notice] extra <"), "extra " + Gateway,
            Gateway.Replace("nickname=", "Nickname="), Gateway.Replace("playerGEID=000100", "playerGEID=100suffix"),
            Gateway.Replace("playerGEID=000100", "playerGEID=\"100\""),
            Gateway.Replace("playerGEID=000100", "playerGEID=000100 playerGEID=200"),
            Gateway.Replace("playerGEID=000100", "playerGEID=000100 playerGEID=broken"),
            Gateway.Replace("session=S", "nickname=\"Other-Pilot\""),
            Gateway.Replace("Pilot-Example", "Pilot Example"), Gateway + " extra",
            Gateway.Replace("11:59:00.000Z", "12:00:01.000Z"), Gateway.Replace("2026-01-01", "2026-02-30"),
            Gateway.Replace("Z>", "+00:00>"), Gateway.Replace(" [Notice]", "  [Notice]"),
            Stamp + " [Notice] " + Fields, Stamp + " [Chat] " + Fields
        })
            Require(!LocalGameTrustedIdentity.TryGateway(line, Now, out _),
                "Non-whitelisted, damaged, duplicate or misplaced gateway fields cannot authorize automatic confirmation.");
        foreach (var eventName in new[] { "Channel Connection Complete", "Channel Destroyed", "Channel Disconnected", "Channel Process Disconnection" })
        {
            var line = Gateway.Replace("Expect Incoming Connection", eventName);
            Require(!LocalGameTrustedIdentity.TryGateway(line, Now, out _) &&
                LocalGameIdentityLine.Parse(line, Now, out _) == LocalGameIdentityLineState.Valid,
                "Other Channel events retain ordinary consistency parsing but are not trusted sources.");
        }
        Require(LocalGameTrustedIdentity.TryLogin(Login, Now, out var login) && login is { PlayerId: "100" },
            "STATE_CURRENT login provides normalized numeric identity.");
        Require(LocalGameTrustedIdentity.TryLogin(Login + " \t", Now, out _), "Trailing whitespace is allowed.");
        foreach (var line in new[] { Login.Replace("[Notice]", "[Warning]"), "extra " + Login,
            Login.Replace("Character: ", "Character:"), Login.Replace("STATE_CURRENT", "STATE_OLD"),
            Login.Replace("STATE_CURRENT", "STATE_CURRENT_OTHER"), Login.Replace("[Login]", ""), Login + " extra",
            Login.Replace("Pilot-Example", "Pilot Example"), Login.Replace("geid 000100", "geid broken"),
            Login.Replace(" - name ", " - othername "), Login.Replace("11:59:00.000Z", "12:00:01.000Z") })
            Require(!LocalGameTrustedIdentity.TryLogin(line, Now, out _), "Only a well-formed current login is trusted.");
        Require(LocalGameTrustedIdentity.TryGateway(Gateway.Replace("000100", "0"), Now, out _) &&
            LocalGameTrustedIdentity.TryLogin(Login.Replace("000100", "0"), Now, out _),
            "Provenance recognizes zero-valued sample IDs without broadening general identity parsing.");
        Require(LocalGameIdentityLine.Parse(Gateway.Replace("000100", "0"), Now, out _) == LocalGameIdentityLineState.Invalid,
            "Existing manual/history parser acceptance remains unchanged.");
    }

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
