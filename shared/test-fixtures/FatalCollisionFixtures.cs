internal sealed record FatalCollisionFixture(string Model, string Instance, string? LocalVehicle,
    bool Accepted, string? Rejection = null, string Pilot = "1", bool ComplexZone = false, bool MissingBracket = false)
{
    internal static readonly FatalCollisionFixture[] Cases =
    [
        new("AEGS_Avenger_Titan", "91001", "AEGS_Avenger_Titan_91001", true),
        new("ANVL_Hornet_F7C_Mk2", "91002", null, true, ComplexZone: true),
        new("DRAK_Cutlass_Black", "91003", null, false, "invalid-player-pilot", Pilot: "0"),
        new("AEGS_Avenger_Titan", "91004", "AEGS_Avenger_Titan_91001", false),
        new("TMBL_Cyclone", "91005", null, false),
        new("DRAK_Cutlass_Black", "91006", null, false, "invalid-vehicle-or-brackets", MissingBracket: true)
    ];

    internal const string Timestamp = "<2026-10-28T12:00:21Z>";
    internal string Release => $"{Timestamp} <Vehicle Control Flow> ClearDriver: Local client node releasing control token for '{Model}_{Instance}'";

    internal string Line
    {
        get
        {
            var zone = ComplexZone ? "A - B(C) - D(E F) - G(H/I/pu/J/K/L/M) N:" : "Fixture";
            var entity = ComplexZone ? "PU_Pilots-Human-Pirate-Pilot_Light_90001" : "FixtureObject";
            const string vector = "x: 0, y: 0, z: 0";
            return $"{Timestamp} [Notice] <FatalCollision> Fatal Collision occured for vehicle {Model}_{Instance} " +
                $"[Part: body, Pos: {vector}, Zone: {zone}, PlayerPilot: {Pilot}{(MissingBracket ? "" : "]")} " +
                $"after hitting entity: {entity} [Zone: {zone}]. Hit Pos: {vector}, Distance: 0, Relative Vel: {vector}, " +
                $"Collider [Id: 90002, Name: UNKNOWN, PhysType: 1, Entity: UNKNOWN, LocalExtents: {vector}], " +
                "LastFrameTime (ms): 1 [Team_LiveExperience][ZoneSystem][Vehicle][Tracking][Position][Physics][Environment]";
        }
    }
}
