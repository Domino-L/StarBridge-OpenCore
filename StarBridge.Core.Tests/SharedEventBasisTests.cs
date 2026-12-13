using StarBridge.Core.Events;

namespace StarBridge.Core.Tests;

internal static class SharedEventBasisTests
{
    internal static void RunAll()
    {
        var joined = DateTimeOffset.Parse("2026-01-01T00:00:00Z");
        var selected = new SharedEventPreferences(new(true, SharedActivityEventTypes.Life),
            [new("A", joined, new(true, SharedActivityEventTypes.Server))]);
        Check(!SharedEventPreferences.Widens(false, selected, false, null), "disabled desired never widens");
        Check(SharedEventPreferences.Widens(true, selected, true, null), "missing current has zero scopes");
        Check(SharedEventPreferences.Widens(true, selected, false, selected), "master-off current has zero scopes");
        Check(!SharedEventPreferences.Widens(true, SharedEventPreferences.Unconfirmed, false, null), "unconfirmed grants nothing");
        Check(!SharedEventPreferences.Widens(true, selected, true, selected), "equal effective choices do not widen");
        var caseOnly = selected with { Communities = [selected.Communities[0] with { Code = "a" }] };
        Check(!SharedEventPreferences.Widens(true, caseOnly, true, selected), "code comparison ignores case");
        var rejoined = caseOnly with { Communities = [caseOnly.Communities[0] with { JoinedAt = joined.AddDays(1) }] };
        Check(SharedEventPreferences.Widens(true, rejoined, true, selected), "rejoin does not inherit old consent");
        var roomOnly = selected with { Communities = [] };
        Check(SharedEventPreferences.Widens(true, selected, true, roomOnly), "new organization starts at zero");
        Check(!SharedEventPreferences.Widens(true, roomOnly, true, selected), "removed organization narrows");
        var mixed = selected with { Room = new(true, SharedActivityEventTypes.Ship), Communities = [] };
        Check(SharedEventPreferences.Widens(true, mixed, true, selected), "one narrowed scope cannot hide another expansion");
        var disabled = selected with { Room = selected.Room with { Enabled = false },
            Communities = [selected.Communities[0] with { Choice = selected.Communities[0].Choice with { Enabled = false } }] };
        Check(!SharedEventPreferences.Widens(true, disabled, true, null), "retained disabled selections grant nothing");
        Console.WriteLine("PASS CONSENT-STATE #26 Core Widens (11 assertions)");
    }
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }
}
