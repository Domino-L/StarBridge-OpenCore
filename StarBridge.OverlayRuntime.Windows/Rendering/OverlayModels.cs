using System.Windows.Media;
using StarBridge.Core.Overlay;
using Brush = System.Windows.Media.Brush;
using Brushes = System.Windows.Media.Brushes;
using Color = System.Windows.Media.Color;

namespace StarBridge.Desktop;

internal enum OverlaySkinRenderKind
{
    Default,
    NightShadow,
    Verdict = 3,
    Installed,
    // The visor projection appearance (open core, default for the in-game overlay).
    Visor
}

internal static class OverlayStartupTransitionPolicy
{
    public static OverlayDisplaySettings ResolveForOpen(
        OverlayDisplaySettings settings,
        bool isGameForeground)
    {
        if (!settings.EnableStartupTransition ||
            !settings.SkipStartupTransitionWhenGameForeground ||
            !isGameForeground)
        {
            return settings;
        }

        return settings with { EnableStartupTransition = false };
    }
}

public sealed record OverlayCommandState(
    string? NoticeTitle,
    string? NoticeText,
    string? FleetTaskTitle,
    string? FleetTaskBrief,
    string? RallyPoint,
    string? RequiredShip);

public sealed record OverlayChatMessage(
    long Sequence,
    string ChannelId,
    string SenderCallsign,
    string SenderGameId,
    string Text,
    DateTimeOffset CreatedAt,
    bool IsSystem,
    bool IsSelf,
    string SenderColor,
    string? SourceLabel = null,
    string? SourceKey = null)
{
    internal Color? SourceColor { get; init; }
    // Main fleet chat (D289 丙): an author Host has not confirmed shows no name at all, never "未知成员".
    internal bool IsMainFleet { get; init; }

    // Native-only author authority; never serialized or persisted.
    internal DateTimeOffset? AuthorValidUntil { get; init; }

    internal OverlayChatMessage WithoutExpiredAuthor(DateTimeOffset now) =>
        AuthorValidUntil is { } until && now >= until
            ? this with { SenderCallsign = "", SenderGameId = "", SenderColor = "" }
            : this;
}

internal static class OverlayChatSourcePalette
{
    internal static readonly Color Blue = Color.FromRgb(83, 190, 255);
    internal static readonly Color Green = Color.FromRgb(125, 255, 176);
    internal static readonly Color Amber = Color.FromRgb(255, 196, 107);
    internal static readonly Color Purple = Color.FromRgb(185, 162, 255);

    private static readonly Color[] Colors = [Blue, Green, Amber, Purple];

    internal static Dictionary<string, Color> Assign(IEnumerable<string> resourceKeys,
        IReadOnlyDictionary<string, Color>? retained = null)
    {
        var keys = resourceKeys.Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray();
        var result = new Dictionary<string, Color>(StringComparer.Ordinal);
        var used = new HashSet<int>();
        if (retained is not null)
        {
            foreach (var key in keys)
            {
                if (!retained.TryGetValue(key, out var color)) continue;
                // R2: a colour shared while more than four sources were on is kept by one source only once four or
                // fewer remain (the first in key order); the others look for a free colour below
                if (!used.Add(Array.IndexOf(Colors, color)) && keys.Length <= Colors.Length) continue;
                result.Add(key, color);
            }
        }
        foreach (var key in keys)
        {
            if (result.ContainsKey(key)) continue;
            // FNV-1a over UTF-8 keeps the preferred slot independent of process and generation.
            uint hash = 2166136261;
            foreach (var value in System.Text.Encoding.UTF8.GetBytes(key))
                hash = unchecked((hash ^ value) * 16777619);

            var slot = (int)(hash % (uint)Colors.Length);
            if (used.Count < Colors.Length)
            {
                while (!used.Add(slot))
                    slot = (slot + 1) % Colors.Length;
            }
            result.Add(key, Colors[slot]);
        }
        return result;
    }
}

// Owned by the native runtime's control dispatcher.
internal sealed class OverlayChatSourceAssignments
{
    private (string Owner, long Generation)? _scope;
    private Dictionary<string, Color> _colors = new(StringComparer.Ordinal);

    internal Dictionary<string, Color> Update(string owner, long generation, IEnumerable<string> keys)
    {
        var scope = (owner, generation);
        _colors = OverlayChatSourcePalette.Assign(keys, _scope == scope ? _colors : null);
        _scope = scope;
        return _colors;
    }

    internal void Clear()
    {
        _scope = null;
        _colors.Clear();
    }
}

public sealed record MemberAvatarRow(
    string Name,
    string Initials,
    string Status,
    string? AvatarPath = null,
    Brush? NameBrush = null,
    bool IsCommander = false,
    string GameId = "",
    string? Callsign = null,
    string? AccountId = null,
    bool IsSelf = false,
    string? LiveStatus = null)
{
    public string PresenceText => PlayerPresencePresentation.Format(
        PlayerPresencePresentation.ResolveShared(LiveStatus, Status));
    public Brush StatusBrush => PlayerPresencePresentation.Brush(
        PlayerPresencePresentation.ResolveShared(LiveStatus, Status));
}

public sealed class OverlayLayoutItem : InformationOverlayLayoutItem
{
    public OverlayLayoutItem(
        string key,
        string title,
        double x,
        double y,
        double width,
        double height,
        Brush brush,
        OverlayHorizontalAnchor? horizontalAnchor = null,
        OverlayVerticalAnchor? verticalAnchor = null,
        bool isLocked = false,
        double textOpacity = 1.0,
        double backgroundOpacity = 1.0,
        double decorationOpacity = 1.0)
        : base(
            key,
            x,
            y,
            width,
            height,
            horizontalAnchor,
            verticalAnchor,
            isLocked,
            textOpacity,
            backgroundOpacity,
            decorationOpacity)
    {
        Title = title;
        Brush = brush;
    }

    public string Title { get; }

    public Brush Brush { get; }

    public static new IEnumerable<OverlayLayoutItem> ParseMany(string? value)
    {
        foreach (var item in InformationOverlayLayoutItem.ParseMany(value))
        {
            yield return new OverlayLayoutItem(
                item.Key,
                GetTitle(item.Key),
                item.X,
                item.Y,
                item.Width,
                item.Height,
                GetBrush(item.Key),
                item.HorizontalAnchor,
                item.VerticalAnchor,
                item.IsLocked,
                item.TextOpacity,
                item.BackgroundOpacity,
                item.DecorationOpacity);
        }
    }

    private static string GetTitle(string key)
    {
        return key switch
        {
            "Notice" => "通讯事件",
            "Squads" => "舰队总览",
            "Members" => "成员状态",
            "Chat" => "场景通讯",
            _ => key
        };
    }

    private static Brush GetBrush(string key)
    {
        return key switch
        {
            "Notice" => Brushes.Yellow,
            "Squads" => Brushes.DeepSkyBlue,
            "Members" => Brushes.Gray,
            "Chat" => Brushes.MediumPurple,
            _ => Brushes.DeepSkyBlue
        };
    }
}
