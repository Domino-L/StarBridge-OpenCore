using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;

internal static class LastDrinkTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 19, 21, 0, 0, TimeSpan.Zero);
    private static DateTimeOffset At(double seconds) => T0.AddSeconds(seconds);
    private static void Check(bool ok, string message) { if (!ok) throw new InvalidOperationException("last drink: " + message); }

    internal static Task Run()
    {
        // Policy: full class names only, ten-minute window inclusive, never before the drink.
        Check(LastDrinkPolicy.IsDrink("drink_bottle_rust_1_a") && !LastDrinkPolicy.IsDrink("Drink_bottle_rust_1") &&
            !LastDrinkPolicy.IsDrink(null) && !LastDrinkPolicy.IsDrink(""), "class matching");
        Check(LastDrinkPolicy.Qualifies(At(0), At(600)) && !LastDrinkPolicy.Qualifies(At(0), At(600.001)) &&
            !LastDrinkPolicy.Qualifies(At(10), At(9)), "window edges");

        // Pick up, thirst rises by 4 within 30 s: confirmed at the rising reading.
        var d = new LastDrinkDetector();
        d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_llb_01_a", At(1)); d.Sample(true, 54, At(10));
        Check(d.ConfirmedAt == At(10), "confirmed by rise");
        Check(d.Liftoff(At(10 + 599)) && d.Qualified is { } q && q.ConfirmedAt == At(10), "liftoff inside window qualifies");
        Check(!d.Liftoff(At(700)), "qualifies once");

        // Picked up but not drunk, rise too small, or rise too late: no confirmation.
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_llb_01_a", At(1)); d.Sample(true, 50, At(5));
        Check(d.ConfirmedAt is null, "not drunk");
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_llb_01_a", At(1)); d.Sample(true, 51.9f, At(5));
        Check(d.ConfirmedAt is null, "rise below 2");
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_llb_01_a", At(1)); d.Sample(true, 50, At(20)); d.Sample(true, 60, At(32));
        Check(d.ConfirmedAt is null, "rise after 30 s");
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_mug_stella_fortuna_1_b", At(1)); d.Sample(true, 52, At(30.9));
        Check(d.ConfirmedAt == At(30.9), "rise of exactly 2 inside the window");

        // Unlisted item, water: ignored even if thirst rises.
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_water_01_a", At(1)); d.Sample(true, 80, At(5));
        Check(d.ConfirmedAt is null, "unlisted ignored");

        // Telemetry unavailable at pickup: first valid reading afterwards is the baseline.
        d = new(); d.Pickup("Drink_bottle_rust_1_a", At(0)); d.Sample(false, 0, At(3));
        d.Sample(true, 40, At(8)); d.Sample(true, 45, At(12));
        Check(d.ConfirmedAt == At(12), "baseline after recovery");
        d = new(); d.Pickup("Drink_bottle_rust_1_a", At(0)); d.Sample(false, 0, At(10)); d.Sample(true, 40, At(31)); d.Sample(true, 50, At(32));
        Check(d.ConfirmedAt is null, "no valid frame within 30 s drops the candidate");
        // An old reading (older than the baseline age) is not a baseline.
        d = new(); d.Sample(true, 10, At(0)); d.Pickup("Drink_bottle_rust_1_a", At(40)); d.Sample(true, 20, At(41));
        Check(d.ConfirmedAt is null && d.Liftoff(At(50)) == false, "stale reading is not a baseline");
        d.Sample(true, 24, At(45));
        Check(d.ConfirmedAt == At(45), "first fresh reading becomes the baseline, rise after it confirms");

        // Liftoff rules: before the drink, after ten minutes, or with no drink: nothing.
        d = new(); Check(!d.Liftoff(At(5)), "no drink");
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_llb_01_a", At(1)); d.Sample(true, 55, At(6));
        Check(!d.Liftoff(At(5)), "liftoff before the drink") ;
        Check(!d.Liftoff(At(6 + 601)) && d.Qualified is null, "liftoff after ten minutes");
        Check(d.Liftoff(At(6 + 600)), "liftoff at ten minutes");

        // A second drink moves the window; reset clears everything.
        d = new(); d.Sample(true, 50, At(0)); d.Pickup("Drink_bottle_llb_01_a", At(1)); d.Sample(true, 55, At(6));
        d.Sample(true, 55, At(100)); d.Pickup("Drink_bottle_rust_1_a", At(101)); d.Sample(true, 60, At(105));
        Check(d.ConfirmedAt == At(105) && d.Liftoff(At(105 + 600)), "second drink extends the window");
        d.Reset();
        Check(d.ConfirmedAt is null && d.Qualified is null && !d.Liftoff(At(1)), "reset");

        // Candidate list is bounded and a flood of pickups cannot confirm without a rise.
        d = new(); d.Sample(true, 50, At(0));
        for (var i = 0; i < 100; i++) d.Pickup("Drink_bottle_llb_01_a", At(1 + i * 0.1));
        d.Sample(true, 50, At(15)); Check(d.ConfirmedAt is null, "flood without rise");
        return Task.CompletedTask;
    }
}
