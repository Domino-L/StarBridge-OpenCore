namespace StarBridge.HostRuntime.Account;

internal static class DailySignBridgeRequestNames
{
    internal const string Read = "dailySign.read";
    internal const string Detail = "dailySign.detail";
    internal const string Draw = "dailySign.draw";
    internal const string Probabilities = "dailySign.probabilities";

    internal static readonly string[] Methods = [Read, Detail, Draw, Probabilities];
}
