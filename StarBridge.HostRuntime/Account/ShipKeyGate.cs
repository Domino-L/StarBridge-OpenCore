using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;

namespace StarBridge.HostRuntime.Account;

internal static class ShipKeyGate
{
    internal const string UnavailableCode = "hangar.ship_key_unavailable";
    internal const string UnsupportedCode = "hangar.ship_key_unsupported";
    internal static readonly CommunityCommand Waiting = new("rejected", "unavailable");

    internal enum Choice { Wait, LocalIds }

    internal static LocalHangarSnapshot Publishable(Choice choice, LocalHangarSnapshot local) =>
        choice == Choice.LocalIds ? local
        : throw new LocalHangarStoreException(UnavailableCode, "The account's ship key is not available yet.");

    internal static string? LocalId(Choice choice, LocalHangarSnapshot local, string published) =>
        choice == Choice.LocalIds ? published : null;

    internal static bool IsUnavailable(LocalHangarStoreException error) => error.Code == UnavailableCode;
}
