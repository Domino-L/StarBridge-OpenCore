using StarBridge.HostRuntime.Records;

internal static partial class LocalDetailedGameplayRecordsTests
{
    private static string Destroy(DateTimeOffset at, string owner) =>
        Row(at, $"<Vehicle Destroyed> {Model}_{Instance} (owner player [{owner}]) reason [Collision]");

    // The live format: class and numbers around the owner, and ", driver [n]".
    private static string DestroyLive(DateTimeOffset at, string owner) =>
        Row(at, $"[Notice] <Vehicle Destroyed> Vehicle '{Model}_{Instance}' [123456789] class '{Model}' " +
            $"(owner player [{owner}], driver [0]) destroyed: reason [Collision] level [0] -> [2] flags [4066] " +
            "killer 'none' [0] authority [0] [Team_CGP4][Vehicle]");

    // Current logs print the numeric playerGEID as the owner of a destroyed
    // vehicle (D1410 follow-up); older logs print the nickname.
    internal static Task DestroyedOwnerIsNumericPlayerId() => InDirectory(_ =>
    {
        const string SecondPilot = "FixtureSecondPilot";
        static int Count(IReadOnlyList<GameplayRecordChange> changes) => changes.Count(change => change.Kind == "destroy");

        Require(Count(Replay([IdentityRow(At), Destroy(At.AddSeconds(5), "42")])) == 1, "numeric owner equals the bound playerGEID");
        Require(Count(Replay([IdentityRow(At), Destroy(At.AddSeconds(5), "0042")])) == 1, "leading zeros do not matter");
        Require(Count(Replay([IdentityRow(At), Destroy(At.AddSeconds(5), "43")])) == 0, "another player's number is not mine");
        Require(Count(Replay([IdentityRow(At), Destroy(At.AddSeconds(5), Other)])) == 0, "another player's name is not mine");
        Require(Count(Replay([IdentityRow(At), Destroy(At.AddSeconds(5), Pilot)])) == 1, "older logs keep matching by name");
        Require(Count(Replay([Destroy(At.AddSeconds(5), "42")])) == 0, "no identity yet means no record");

        // Real logs add ", driver [n]" after the owner (D1410 follow-up).
        Require(Count(Replay([IdentityRow(At), DestroyLive(At.AddSeconds(5), "42")])) == 1, "live format with a driver, numeric owner");
        Require(Count(Replay([IdentityRow(At), DestroyLive(At.AddSeconds(5), "43")])) == 0, "live format, someone else's number");
        Require(Count(Replay([IdentityRow(At), DestroyLive(At.AddSeconds(5), Pilot)])) == 1, "live format, nickname owner");

        // Switching accounts inside one log: the number of the account in use at
        // that moment decides, not the first one seen.
        var switched = Replay([IdentityRow(At), Destroy(At.AddSeconds(5), "42"),
            Row(At.AddSeconds(10), $"[Notice] nickname=\"{SecondPilot}\" playerGEID=77"),
            Destroy(At.AddSeconds(15), "42"), Destroy(At.AddSeconds(20), "77")]);
        Require(Count(switched) == 2 && switched.Count(change => change.Kind == "destroy" && change.At == At.AddSeconds(5)) == 1 &&
            switched.Count(change => change.Kind == "destroy" && change.At == At.AddSeconds(20)) == 1,
            "only the owner number of the active account counts");
    });
}
