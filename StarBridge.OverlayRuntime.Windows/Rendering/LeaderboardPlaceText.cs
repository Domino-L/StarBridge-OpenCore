namespace StarBridge.Desktop;

using System.Globalization;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Overlay;

/// <summary>The words of a new top-100 place in the overlay's language.</summary>
internal static class LeaderboardPlaceText
{
    /// <summary>The timed achievements' names, shared with the achievement card.</summary>
    internal static string AchievementName(SwiftTrack track, bool english, bool traditional) => track switch
    {
        SwiftTrack.Tsg => english ? "TSG · Blitz" : traditional ? "打擊群·閃擊" : "打击群·闪击",
        SwiftTrack.Hyperion => english ? "Hyperion: Swift" : "海伯利安·疾行",
        SwiftTrack.Orison => english ? "Siege of Orison: Rapid Response" : traditional ? "奧里森之圍·馳援" : "奥里森之围·驰援",
        _ => throw new ArgumentOutOfRangeException(nameof(track))
    };

    internal static OverlayRankSlot SlotFor(LeaderboardPlaceBannerNotice notice, string language)
    {
        var english = !language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var traditional = !english && (language.Contains("TW", StringComparison.OrdinalIgnoreCase) ||
            language.Contains("Hant", StringComparison.OrdinalIgnoreCase));
        var name = AchievementName(notice.Track, english, traditional);
        var place = notice.Place.ToString(CultureInfo.InvariantCulture);
        // Whole seconds, rounded down, as the client's banner and the board show them.
        var (minutes, seconds) = Math.DivRem(notice.BestMs / 1000, 60);
        var time = (Minutes: minutes.ToString(CultureInfo.InvariantCulture), Seconds: seconds.ToString(CultureInfo.InvariantCulture));
        return new(notice.Id, notice.Place,
            english ? $"Top 100 · {name}" : traditional ? $"進入排行榜前 100 · {name}" : $"进入排行榜前 100 · {name}",
            english ? $"Rank {place}" : $"第 {place} 名",
            english ? $"Time {time.Minutes} min {time.Seconds} s"
                : traditional ? $"用時 {time.Minutes} 分 {time.Seconds} 秒" : $"用时 {time.Minutes} 分 {time.Seconds} 秒");
    }
}
