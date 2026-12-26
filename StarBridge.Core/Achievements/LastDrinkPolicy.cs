namespace StarBridge.Core.Achievements;

/// <summary>
/// Rules for the "last drink" journey card: a confirmed drink, then a ship lift-off
/// within ten minutes. Pure data and arithmetic; no clock, no IO.
/// </summary>
public static class LastDrinkPolicy
{
    // Full class names only (case-insensitive), never prefixes. Confirmed by the user, D1650/D1649.
    private static readonly HashSet<string> DrinkClasses = new(StringComparer.OrdinalIgnoreCase)
    {
        "Drink_bottle_llb_01_a",
        "Drink_bottle_llb_01_gen_a",
        "Drink_bottle_llb_01_pike_a",
        "Drink_bottle_rust_1_a",
        "Drink_bottle_beer_01_smoltz_a",
        "Drink_bottle_hoffdor_01_a",
        "Drink_mug_stella_fortuna_1_a",
        "Drink_mug_stella_fortuna_1_b",
    };

    /// <summary>A drink only counts when thirst rises this much after the item reaches the hand.</summary>
    public const float MinimumThirstRise = 2f;
    public static readonly TimeSpan ConfirmWindow = TimeSpan.FromSeconds(30);
    /// <summary>The newest reading used as a baseline may be this old at pickup time.</summary>
    public static readonly TimeSpan BaselineMaxAge = TimeSpan.FromSeconds(15);
    public static readonly TimeSpan LiftoffWindow = TimeSpan.FromMinutes(10);

    public static bool IsDrink(string? itemClass) => itemClass is { Length: > 0 } && DrinkClasses.Contains(itemClass);

    /// <summary>True when the lift-off follows the confirmed drink by at most ten minutes.</summary>
    public static bool Qualifies(DateTimeOffset confirmedAt, DateTimeOffset liftoffAt)
    {
        var gap = liftoffAt - confirmedAt;
        return gap >= TimeSpan.Zero && gap <= LiftoffWindow;
    }
}
