using StarBridge.OverlayRuntime.Windows;

internal static class AchievementCelebrationAppearanceTests
{
    internal static void Run()
    {
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                var defaultCard = new AchievementCelebrationCard("zh-CN", false, false);
                var explicitCard = new AchievementCelebrationCard("zh-CN", false, false, appearanceId: "g1");
                var unknownCard = new AchievementCelebrationCard("zh-CN", false, false, appearanceId: "unknown");
                if (defaultCard.AppearanceId != "g1" || explicitCard.AppearanceId != "g1" || unknownCard.AppearanceId != "g1")
                    throw new InvalidOperationException("Default, explicit and unknown appearance IDs must resolve to g1.");
            }
            catch (Exception error) { failure = error; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (failure is not null) throw new InvalidOperationException("Celebration appearance selection failed.", failure);
    }
}
