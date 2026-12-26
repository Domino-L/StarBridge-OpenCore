using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Numerics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using StarBridge.Core.Presence;
using SharpGen.Runtime;
using Vortice;
using Vortice.DCommon;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DirectComposition;
using Vortice.DirectWrite;
using Vortice.DXGI;
using Vortice.Mathematics;
using D2DFactoryType = Vortice.Direct2D1.FactoryType;
using D2DTextAntialiasMode = Vortice.Direct2D1.TextAntialiasMode;
using D3DFeatureLevel = Vortice.Direct3D.FeatureLevel;
using D3D11Api = Vortice.Direct3D11.D3D11;
using DCompApi = Vortice.DirectComposition.DComp;
using DWriteFontStretch = Vortice.DirectWrite.FontStretch;
using DWriteFontStyle = Vortice.DirectWrite.FontStyle;
using DWriteFontWeight = Vortice.DirectWrite.FontWeight;
using DWriteFactoryType = Vortice.DirectWrite.FactoryType;
using DWriteTextAlignment = Vortice.DirectWrite.TextAlignment;
using DxgiAlphaMode = Vortice.DXGI.AlphaMode;
using DxgiFormat = Vortice.DXGI.Format;
using WpfRect = System.Windows.Rect;
using WpfVisibility = System.Windows.Visibility;

namespace StarBridge.Desktop;

/// <summary>Frame state, palette and row records shared by every drawing partial.</summary>
internal sealed partial class OverlayCompositionHudWindow
{
    private readonly record struct BrushKey(byte R, byte G, byte B, byte A);

    internal readonly record struct HudColor(byte R, byte G, byte B, byte A)
    {
        public static HudColor FromRgb(byte red, byte green, byte blue, byte alpha = 255)
        {
            return new HudColor(red, green, blue, alpha);
        }
    }

    private sealed record OverlayHudPalette(
        HudColor PanelBackground,
        HudColor PanelBorder,
        HudColor Title,
        HudColor Text,
        HudColor Muted,
        HudColor Alert,
        HudColor Online,
        HudColor Offline,
        HudColor Crosshair,
        HudColor CrosshairAlert,
        HudColor Background);

    private sealed record OverlayCompositionModuleStyle(
        double TextOpacity,
        double BackgroundOpacity,
        double DecorationOpacity)
    {
        public static OverlayCompositionModuleStyle Default { get; } = new(1.0, 1.0, 1.0);
    }

    private sealed record OverlayCompositionFrameState(
        double Width,
        double Height,
        double Opacity,
        OverlayHudPalette Palette,
        OverlaySkinRenderKind RenderKind,
        bool ShowNotice,
        bool ShowSquads,
        bool ShowMembers,
        bool ShowChat,
        bool ShowCrosshair,
        bool ShowEvents,
        WpfRect NoticeRect,
        WpfRect SquadsRect,
        WpfRect MembersRect,
        WpfRect ChatRect,
        WpfRect EventRect,
        OverlayCompositionModuleStyle EventStyle,
        OverlayCompositionModuleStyle NoticeStyle,
        OverlayCompositionModuleStyle SquadsStyle,
        OverlayCompositionModuleStyle MembersStyle,
        OverlayCompositionModuleStyle ChatStyle,
        IReadOnlyList<string> ModuleDrawOrder,
        OverlayEventNotificationSide EventSide,
        string FleetNoticeTitle,
        string FleetNotice,
        string NoticeTimerLabel,
        string SquadsTitle,
        string SquadPrimaryName,
        string SquadSummary,
        string SquadServerSummary,
        string SquadFocusLine,
        string OverviewLocationPlaceholder,
        string OverviewLocationPlaceholderMetric,
        IReadOnlyList<OverlayOverviewLocationCount> OverviewTopLocations,
        OverlayOverviewLocationLayoutResult OverviewLocationLayout,
        string MembersTitle,
        IReadOnlyList<OverlayCompositionMemberRow> MemberRows,
        string ChatTitle,
        OverlayChatDisplayMode ChatDisplayMode,
        OverlayChatSide ChatSide,
        double ChatBarrageFontSize,
        OverlayChatBarrageRegion ChatBarrageRegion,
        OverlayChatBarrageDensity ChatBarrageDensity,
        bool ChatBarrageAvoidCenter,
        OverlayChatTextEdgeStrength ChatTextEdgeStrength,
        IReadOnlyList<OverlayCompositionEventRow> ChatRows,
        int ChatPulse,
        bool ChatBarrageMotionEnabled,
        bool HideMemberStatus,
        double MemberNameRatio,
        string HotkeyLabel,
        OverlayCrosshairMode CrosshairMode,
        double CrosshairSize,
        double CrosshairThickness,
        double CrosshairOpacity,
        bool CrosshairShowCenterMark,
        double CrosshairCenterMarkSize,
        double CrosshairGap,
        double CrosshairOutlineOpacity,
        double EventAnimationScale,
        IReadOnlyList<OverlayCompositionEventRow> EventRows,
        int EventPulse,
        OverlayStartupTransitionFrameRate StartupTransitionFrameRate,
        OverlayAnimationFrameRate AnimationFrameRate)
    {
        public long AppearanceEpoch { get; init; }
        public OverlayAnimationFrameRate BarrageFrameRate { get; init; }
        public IReadOnlyList<OverlayAppearanceActivity> CommunicationAppearanceActivities { get; init; } = [];
        public OverlaySkin AppearanceSkin { get; init; }
        public OverlayAppearanceOptions AppearanceOptions { get; init; } = OverlayAppearanceOptions.Empty;
        public OverlayModuleSourceLabels SourceLabels { get; init; } = OverlayModuleSourceLabels.Empty;
        public OverlayModuleEmptyStates EmptyStates { get; init; } = OverlayModuleEmptyStates.Empty;
        public string EmptyNoticeTitle { get; init; } = "NOTICE";
        public string EmptyEventsTitle { get; init; } = "EVENTS";
        // Top notice slot extras: rally accent, a right-aligned hint/side mark, its colour.
        public bool NoticeAccent { get; init; }
        /// <summary>When the rally holding the notice slot is due (null when no rally holds it).</summary>
        public DateTimeOffset? NoticeExpiresAt { get; init; }
        public string? NoticeMeta { get; init; }
        public bool NoticeMetaAccent { get; init; }
        /// <summary>The place of a top-100 notice in the slot (0: not a rank notice; D1478, D1506).</summary>
        public int NoticeRankPlace { get; init; }
        // Unread direct messages: a mark on the chat title, or beside the top slot.
        public string? ChatUnread { get; init; }
        public string? NoticeUnread { get; init; }
        public OverlayMemberPagingFrame MemberPaging { get; init; } = OverlayMemberPagingFrame.Single;
        public StarBridge.HostRuntime.Telemetry.QuantumTravelState? QuantumTravelState { get; init; }
        public bool TelemetryHintAllowed { get; init; }
        public OverlayOverviewFacts? OverviewFacts { get; init; }
        public int? RoomSameServerCount { get; init; }
        public string? OfficialFleetSameServerSummary { get; init; }
        /// <summary>Every member's realtime state is unknown (the read went stale).</summary>
        public bool RealtimeStatusUnknown { get; init; }
        /// <summary>Every event member's display name, on any page (where an event's name ends, D837).</summary>
        public IReadOnlyList<string> EventMemberNames { get; init; } = [];



        public bool VisorStyle => RenderKind == OverlaySkinRenderKind.Visor;
    }

    private sealed record OverlayCompositionMemberRow(
        string DisplayName,
        string Status,
        string Ship,
        string Location,
        HudColor StatusColor,
        string? Key = null,
        OverlayRosterGroup? Group = null,
        DateTimeOffset? CueStartedAtUtc = null,
        StarBridge.Core.Presence.PlayerPresenceKind? Presence = null,
        bool IsSelf = false,
        bool SelfInvisible = false);

    private sealed record OverlayCompositionEventRow(
        string Title,
        string Detail,
        string Timestamp,
        float SlideOffsetX,
        float Opacity,
        float MotionProgress,
        bool IsEntering,
        bool IsExiting,
        DateTimeOffset BarrageStartedAtUtc,
        double BarrageDurationSeconds,
        int BarrageLane,
        bool IsBarrageActive,
        HudColor AccentColor)
    {
        public OverlayAppearanceActivity AppearanceActivity { get; init; }
        public System.Windows.Media.Color? ChatSourceColor { get; init; }
        public bool IsDirectChat { get; init; }
        /// <summary>The view model's own row this snapshot was taken from: one event across frames, even when two events read the same.</summary>
        public object? Source { get; init; }
        /// <summary>The event kind and whether it is a loss: the visor colours the title by them (11-12).</summary>
        public StarBridge.Core.Overlay.OverlayEventNotificationTypes EventType { get; init; }
        public string? ContractMarkup { get; init; }
        public int NameLength { get; init; }
        public bool Negative { get; init; }
    }

}
