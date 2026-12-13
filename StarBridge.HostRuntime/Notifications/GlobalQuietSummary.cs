namespace StarBridge.HostRuntime.Notifications;

public enum GlobalQuietSummaryKind
{
    Rally, Direct, FriendRequest, Room, Community, Trade, Achievement, Hangar, GameIdentity, Activity
}

public sealed record GlobalQuietSummarySnapshot(
    IReadOnlyDictionary<GlobalQuietSummaryKind, int> Counts,
    string? LatestRallyId,
    DateTimeOffset? LatestRallyUntilUtc,
    long Generation)
{
    public string? RallyIdAt(DateTimeOffset nowUtc) =>
        LatestRallyUntilUtc is { } until && until > nowUtc ? LatestRallyId : null;

    public string Format(bool zh)
    {
        var parts = new List<string>();
        foreach (var kind in Enum.GetValues<GlobalQuietSummaryKind>())
        {
            if (!Counts.TryGetValue(kind, out var count) || count <= 0)
                continue;
            parts.Add((kind, zh) switch
            {
                (GlobalQuietSummaryKind.Rally, true) => $"召集 {count} 次",
                (GlobalQuietSummaryKind.Direct, true) => $"私信 {count} 条",
                (GlobalQuietSummaryKind.FriendRequest, true) => $"好友申请 {count} 条",
                (GlobalQuietSummaryKind.Room, true) => $"房间提醒 {count} 条",
                (GlobalQuietSummaryKind.Community, true) => $"组织消息 {count} 条",
                (GlobalQuietSummaryKind.Trade, true) => $"交易提醒 {count} 条",
                (GlobalQuietSummaryKind.Achievement, true) => $"获得成就 {count} 个",
                (GlobalQuietSummaryKind.Hangar, true) => "机库状态有变化",
                (GlobalQuietSummaryKind.GameIdentity, true) => "游戏身份不一致",
                (GlobalQuietSummaryKind.Activity, true) => $"活动提醒 {count} 条",
                (GlobalQuietSummaryKind.Rally, false) => $"Rallies: {count}",
                (GlobalQuietSummaryKind.Direct, false) => $"Direct messages: {count}",
                (GlobalQuietSummaryKind.FriendRequest, false) => $"Friend requests: {count}",
                (GlobalQuietSummaryKind.Room, false) => $"Room reminders: {count}",
                (GlobalQuietSummaryKind.Community, false) => $"Community messages: {count}",
                (GlobalQuietSummaryKind.Trade, false) => $"Trade reminders: {count}",
                (GlobalQuietSummaryKind.Achievement, false) => $"Achievements earned: {count}",
                (GlobalQuietSummaryKind.Hangar, false) => "Hangar status changed",
                (GlobalQuietSummaryKind.GameIdentity, false) => "Game identity mismatch",
                _ => $"Activity reminders: {count}"
            });
        }
        return string.Join(zh ? "、" : " · ", parts);
    }
}

internal sealed class GlobalQuietSummary
{
    private readonly Dictionary<GlobalQuietSummaryKind, int> _counts = new();
    private readonly HashSet<string> _rallies = new(StringComparer.Ordinal);
    private string? _latestRallyId;
    private DateTimeOffset? _latestRallyUntilUtc;

    public void Hold(QuietKind kind, string? rallyId, DateTimeOffset? rallyUntilUtc, int count = 1)
    {
        GlobalQuietSummaryKind? category = kind switch
        {
            QuietKind.RallyBanner or QuietKind.RallyHotkeys => GlobalQuietSummaryKind.Rally,
            QuietKind.CardDirect => GlobalQuietSummaryKind.Direct,
            QuietKind.CardFriendRequest => GlobalQuietSummaryKind.FriendRequest,
            QuietKind.CardRoom => GlobalQuietSummaryKind.Room,
            QuietKind.CardCommunity => GlobalQuietSummaryKind.Community,
            QuietKind.CardTrade => GlobalQuietSummaryKind.Trade,
            QuietKind.Achievement => GlobalQuietSummaryKind.Achievement,
            QuietKind.ExecHangar => GlobalQuietSummaryKind.Hangar,
            QuietKind.GameIdentity => GlobalQuietSummaryKind.GameIdentity,
            QuietKind.CardActivity => GlobalQuietSummaryKind.Activity,
            _ => null
        };
        if (category is null)
            return;
        if (category == GlobalQuietSummaryKind.Rally && !string.IsNullOrWhiteSpace(rallyId))
        {
            if (!_rallies.Add(rallyId))
            {
                if (rallyId == _latestRallyId && rallyUntilUtc is not null)
                    _latestRallyUntilUtc = rallyUntilUtc;
                return;
            }
            _latestRallyId = rallyId;
            _latestRallyUntilUtc = rallyUntilUtc;
        }
        _counts[category.Value] = (int)Math.Min(int.MaxValue, (long)_counts.GetValueOrDefault(category.Value) + count);
    }

    public GlobalQuietSummarySnapshot? Take(long generation)
    {
        if (_counts.Count == 0)
            return null;
        var snapshot = new GlobalQuietSummarySnapshot(
            new System.Collections.ObjectModel.ReadOnlyDictionary<GlobalQuietSummaryKind, int>(new Dictionary<GlobalQuietSummaryKind, int>(_counts)),
            _latestRallyId, _latestRallyUntilUtc, generation);
        Clear();
        return snapshot;
    }

    public void Clear()
    {
        _counts.Clear();
        _rallies.Clear();
        _latestRallyId = null;
        _latestRallyUntilUtc = null;
    }
}
