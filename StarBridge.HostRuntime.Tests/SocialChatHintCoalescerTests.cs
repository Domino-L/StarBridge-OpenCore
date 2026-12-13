using StarBridge.HostRuntime.Notifications;

// D413 step 1: SCM Core chat hints become at most one socialSpaces.changed per
// two seconds; the first hint is never delayed and the last one is never lost.
internal static class SocialChatHintCoalescerTests
{
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }

    internal static Task Run()
    {
        var clock = new CelebrationTestClock();
        var published = new List<long>();
        var hints = new SocialChatHintCoalescer(published.Add, clock);

        hints.Hint(7);
        Check(published.SequenceEqual([7L]), "The first hint publishes at once");
        for (var i = 0; i < 20; i++) hints.Hint(7);
        Check(published.Count == 1, "A burst inside the window does not publish again");
        clock.Advance(TimeSpan.FromSeconds(1.9));
        Check(published.Count == 1, "Nothing publishes before the window ends");
        clock.Advance(TimeSpan.FromSeconds(0.1));
        Check(published.SequenceEqual([7L, 7L]), "The burst collapses into one trailing publish");

        // The trailing publish opens a new window: a steady stream stays at one per window.
        hints.Hint(8);
        Check(published.Count == 2, "A hint right after a trailing publish waits for the window");
        clock.Advance(SocialChatHintCoalescer.Window);
        Check(published.SequenceEqual([7L, 7L, 8L]), "It publishes once, with the latest generation");

        // A quiet window closes; the next hint is immediate again.
        clock.Advance(SocialChatHintCoalescer.Window);
        Check(published.Count == 3, "A quiet window publishes nothing");
        hints.Hint(9);
        Check(published.SequenceEqual([7L, 7L, 8L, 9L]), "After quiet, the next hint is immediate");

        hints.Hint(9);
        hints.Dispose();
        clock.Advance(SocialChatHintCoalescer.Window);
        hints.Hint(10);
        Check(published.Count == 4, "After dispose nothing publishes, pending or new");
        Console.WriteLine("PASS D413 Core chat hints coalesce: immediate first, one trailing per 2 s, none after dispose");
        return Task.CompletedTask;
    }
}
