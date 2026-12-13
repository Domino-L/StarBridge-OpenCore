using System.Numerics;
using Vortice.Direct2D1;
using Vortice.DirectWrite;
using Vortice.Mathematics;
using DWriteTextAlignment = Vortice.DirectWrite.TextAlignment;
using WpfRect = System.Windows.Rect;
using HudColor = StarBridge.Desktop.OverlayCompositionHudWindow.HudColor;

namespace StarBridge.Desktop;

/// <summary>The chat module: message list and barrage.</summary>
internal sealed partial class OverlayCompositionHudWindow
{
    private void DrawChatPanel(ID2D1RenderTarget target, OverlayCompositionFrameState state)
    {
        // Barrage stays barrage: with nothing to show (still syncing or unavailable)
        // it draws nothing, rather than falling back to a list box for the message.
        if (state.ChatDisplayMode == OverlayChatDisplayMode.FullScreenBarrage)
        {
            if (state.EmptyStates.Chat is null) DrawChatBarrage(target, state);
            return;
        }

        var rect = state.ChatRect;
        var style = state.ChatStyle;
        var textOpacity = state.Opacity * style.TextOpacity;
        DrawPanelFrame(target, rect, state, 28, 142, 28, 126, style.BackgroundOpacity, style.DecorationOpacity);
        var left = (float)rect.X + 18;
        var titleLeft = (float)rect.X + 18;
        var top = (float)rect.Y + 14;
        var contentWidth = (float)Math.Max(1, rect.Width - 36);
        var contentTop = top + 30;
        var contentBottom = (float)rect.Bottom - 8;
        var clipRect = RectF((float)rect.X, (float)rect.Y, (float)rect.Width, (float)rect.Height);
        var chatTitleFormat = _titleFormat;
        DrawSourceHeader(
            target,
            state.ChatTitle,
            state.SourceLabels.Chat,
            state.SourceLabels.IsOwn(OverlayModuleFlags.Chat),
            chatTitleFormat,
            titleLeft,
            top,
            Math.Max(1, (float)rect.Right - titleLeft - 28),
            state,
            textOpacity);
        var chatMeta = state.ChatTitle.Contains("房间", StringComparison.OrdinalIgnoreCase) ||
                       state.ChatTitle.Equals("ROOM CHAT", StringComparison.OrdinalIgnoreCase)
            ? "ROOM CHAT"
            : "FLEET CHAT";

        if (DrawModuleEmptyMessage(target, state.EmptyStates.Chat, left, contentTop, contentWidth,
                contentBottom - contentTop, state, textOpacity)) return;
        var cursorTop = contentTop;
        target.PushAxisAlignedClip(clipRect, AntialiasMode.PerPrimitive);
        try
        {
            for (var index = state.ChatRows.Count - 1; index >= 0; index--)
            {
                var row = state.ChatRows[index];
                var titleWidth = Math.Max(30, contentWidth - 58);
                var detailHeight = MeasureWrappedTextHeight(row.Detail, _eventDetailFormat, contentWidth - 12, 42, 14);
                var desiredRowHeight = Math.Max(42, 22 + detailHeight + 8);
                var availableHeight = contentBottom - cursorTop;
                if (availableHeight < 42)
                {
                    break;
                }

                var rowHeight = index == state.ChatRows.Count - 1
                    ? Math.Min(desiredRowHeight, availableHeight)
                    : desiredRowHeight;
                if (rowHeight > availableHeight)
                {
                    break;
                }

                var detailMaxHeight = Math.Max(14, rowHeight - 30);
                FillRect(target, left, cursorTop + 3, 2, rowHeight - 10, row.AccentColor, textOpacity * 0.78);
                DrawText(target, row.Title, _eventTitleFormat, left + 10, cursorTop, titleWidth, 18, row.AccentColor, textOpacity);
                DrawText(target, row.Timestamp, _mutedRightFormat, left + contentWidth - 48, cursorTop, 48, 18, state.Palette.Muted, textOpacity * 0.78);
                DrawWrappedText(target, row.Detail, _eventDetailFormat, left + 10, cursorTop + 20, contentWidth - 12, detailMaxHeight, state.Palette.Text, textOpacity * 0.92);

                cursorTop += rowHeight;
            }
        }
        finally
        {
            target.PopAxisAlignedClip();
        }
    }

    private void DrawChatBarrage(ID2D1RenderTarget target, OverlayCompositionFrameState state)
    {
        EnsureChatBarrageTextFormats((float)state.ChatBarrageFontSize);
        var style = state.ChatStyle;
        var safeTop = (float)Math.Clamp(state.Height * 0.08, 54, 108);
        var safeBottom = state.ChatBarrageRegion switch
        {
            OverlayChatBarrageRegion.Upper => (float)(state.Height * 0.38),
            OverlayChatBarrageRegion.FullScreen => (float)(state.Height * 0.92),
            _ => (float)(state.Height * 0.66)
        };
        safeBottom = Math.Max(safeTop + 1, safeBottom);
        var laneSpacing = state.ChatBarrageDensity switch
        {
            OverlayChatBarrageDensity.Sparse => (float)state.ChatBarrageFontSize + 24,
            OverlayChatBarrageDensity.Dense => (float)state.ChatBarrageFontSize + 8,
            _ => (float)state.ChatBarrageFontSize + 15
        };
        var maximumLanes = state.ChatBarrageDensity switch
        {
            OverlayChatBarrageDensity.Sparse => 5,
            OverlayChatBarrageDensity.Dense => 12,
            _ => 9
        };
        var laneCount = Math.Clamp((int)Math.Floor((safeBottom - safeTop) / laneSpacing) + 1, 1, maximumLanes);
        var textOpacity = state.Opacity * style.TextOpacity;
        var now = _frameNowUtc;
        var fontScale = (float)(state.ChatBarrageFontSize / 16d);
        var appearance = state.VisorStyle ? OverlayBarrageAppearances.Get(SettingsVisorAppearance) : null;
        var animateEntry = appearance is not null && state.ChatBarrageMotionEnabled && VisorModuleMotion;
        (string Title, float TitleWidth, float DetailWidth, float TimestampWidth, float TitleDetailGap,
            float TimestampGap, float HeadWidth, OverlayBarrageCaption? Caption, float CaptionWidth,
            float CaptionGap, float Travel) MeasureRow(OverlayCompositionEventRow row)
        {
            // an unnamed main fleet row (D289) is drawn without a name; the hidden-sender setting already reads "聊天消息"
            var title = row.Title ?? "";
            var titleWidth = title.Length == 0 ? 0 : MeasureBarrageTextWidth(title, _chatBarrageTitleFormat, state.ChatBarrageFontSize, 0, 9, 260);
            var detailWidth = MeasureBarrageTextWidth(row.Detail, _chatBarrageTextFormat, state.ChatBarrageFontSize, 1, 18, 980);
            var timestampWidth = string.IsNullOrWhiteSpace(row.Timestamp)
                ? 0
                : MeasureBarrageTextWidth(row.Timestamp, _chatBarrageTimestampFormat, state.ChatBarrageFontSize * 0.72, 2, 28, 58);
            var titleDetailGap = titleWidth > 0 ? 8 * fontScale : 0;
            var timestampGap = timestampWidth > 0 ? 10 * fontScale : 0;
            var headWidth = (appearance?.GetHeadWidth(row.IsDirectChat) ?? 18) * fontScale;
            var caption = row.IsDirectChat ? appearance?.DirectCaption : null;
            var captionWidth = caption is { } label
                ? MeasureBarrageTextWidth(label.Text, _chatBarrageTimestampFormat, state.ChatBarrageFontSize * 0.72, 2, 0, 58)
                : 0;
            var captionGap = captionWidth > 0 ? 6 * fontScale : 0;
            var totalWidth = headWidth + titleWidth + titleDetailGap + detailWidth + timestampGap + timestampWidth;
            if (captionWidth > 0) totalWidth += captionGap + captionWidth;
            var travel = (float)state.Width + totalWidth + 120;
            return (title, titleWidth, detailWidth, timestampWidth, titleDetailGap, timestampGap, headWidth,
                caption, captionWidth, captionGap, travel);
        }

        var layouts = animateEntry ? state.ChatRows.Select(MeasureRow).ToArray() : null;
        var eligible = layouts is null ? null : ResolveBarrageBreaches(state.ChatRows, now, index => layouts[index].Travel);
        for (var index = 0; index < state.ChatRows.Count; index++)
        {
            var row = state.ChatRows[index];
            var (title, titleWidth, detailWidth, timestampWidth, titleDetailGap, timestampGap, headWidth,
                caption, captionWidth, captionGap, travel) = layouts is null ? MeasureRow(row) : layouts[index];
            var durationMs = Math.Max(1, row.BarrageDurationSeconds * 1000);
            var progress = state.ChatBarrageMotionEnabled && row.IsBarrageActive
                ? (float)Math.Clamp((now - row.BarrageStartedAtUtc).TotalMilliseconds / durationMs, 0, 1)
                : 0.2f;
            var x = (float)state.Width + 48 - travel * progress;
            var lane = Math.Abs(row.BarrageLane) % laneCount;
            var y = ResolveChatBarrageLaneY(state, lane, laneCount, safeTop, safeBottom);
            var exitFade = (1 - progress) / 0.055f;
            var edgeFade = appearance is null
                ? Math.Clamp(Math.Min(progress / 0.035f, exitFade), 0, 1)
                : Math.Clamp(exitFade, 0, 1);
            var alpha = textOpacity * row.Opacity * edgeFade;
            if (!state.ChatBarrageMotionEnabled)
            {
                alpha = textOpacity * row.Opacity;
            }



            var textHeight = (float)state.ChatBarrageFontSize + 8;
            var breach = false;
            OverlayBarrageRow appearanceRow = default;
            if (appearance is null)
            {
                FillRect(target, x, y + 5, Math.Max(2, 3 * fontScale), Math.Max(8, 11 * fontScale), row.AccentColor, alpha * 0.86);
            }
            else
            {
                var entrySeconds = ((float)state.Width - x) / (travel / (float)(durationMs / 1000));
                breach = eligible?[index] == true;
                var sourceColor = row.ChatSourceColor is { } color
                    ? HudColor.FromRgb(color.R, color.G, color.B, color.A)
                    : row.AccentColor;
                appearanceRow = new OverlayBarrageRow(x, y, (float)state.Width, (float)state.ChatBarrageFontSize,
                    (float)alpha, breach ? entrySeconds : float.PositiveInfinity, sourceColor, row.IsDirectChat,
                    row.BarrageStartedAtUtc.Ticks.GetHashCode() ^ row.BarrageLane);
                appearance.DrawHead(target, appearanceRow);
            }

            var textX = x + headWidth;
            if (titleWidth > 0)
                DrawChatBarrageText(target, title, _chatBarrageTitleFormat, textX, y, titleWidth, textHeight, appearance?.NameColor ?? row.AccentColor, alpha, state.ChatTextEdgeStrength);
            textX += titleWidth + titleDetailGap;
            DrawChatBarrageText(target, row.Detail, _chatBarrageTextFormat, textX, y, detailWidth, textHeight, state.Palette.Text, alpha, state.ChatTextEdgeStrength);
            if (timestampWidth > 0)
            {
                DrawChatBarrageText(target, row.Timestamp, _chatBarrageTimestampFormat, textX + detailWidth + timestampGap, y + 2, timestampWidth, textHeight, state.Palette.Muted, alpha * 0.72, state.ChatTextEdgeStrength);
            }
            if (caption is { } directCaption && captionWidth > 0)
            {
                DrawChatBarrageText(target, directCaption.Text, _chatBarrageTimestampFormat,
                    textX + detailWidth + timestampGap + timestampWidth + captionGap, y + 2, captionWidth, textHeight,
                    directCaption.Color, alpha * 0.85, state.ChatTextEdgeStrength);
            }

            if (breach) appearance?.DrawBreach(target, appearanceRow);
        }
    }

    private static bool[] ResolveBarrageBreaches(IReadOnlyList<OverlayCompositionEventRow> rows,
        DateTimeOffset now, Func<int, float> travelAt)
    {
        var entries = new List<(DateTimeOffset EntryAt, int Index)>(rows.Count);
        var window = TimeSpan.FromMilliseconds(500);
        for (var index = 0; index < rows.Count; index++)
        {
            var row = rows[index];
            if (!row.IsBarrageActive) continue;
            var durationMs = Math.Max(1, row.BarrageDurationSeconds * 1000);
            var entryAt = row.BarrageStartedAtUtc.AddMilliseconds(48d * durationMs / travelAt(index));
            // An entrant can only affect rows from the following 500 ms.
            if (entryAt <= now && now - entryAt < window + window) entries.Add((entryAt, index));
        }

        entries.Sort();
        var eligible = new bool[rows.Count];
        for (var index = 0; index < entries.Count; index++)
        {
            var (entryAt, rowIndex) = entries[index];
            // Row order breaks exact ties. A slot is decided at entry, even after its predecessors age out.
            eligible[rowIndex] = now - entryAt < window &&
                (index < 4 || entryAt - entries[index - 4].EntryAt >= window);
        }

        return eligible;
    }

    private static float ResolveChatBarrageLaneY(
        OverlayCompositionFrameState state,
        int lane,
        int laneCount,
        float safeTop,
        float safeBottom)
    {
        if (!state.ChatBarrageAvoidCenter || state.ChatBarrageRegion == OverlayChatBarrageRegion.Upper)
        {
            return laneCount <= 1 ? safeTop : safeTop + (safeBottom - safeTop) * lane / (laneCount - 1);
        }

        var upperBottom = (float)Math.Min(safeBottom, state.Height * 0.39);
        var lowerTop = (float)Math.Max(safeTop, state.Height * 0.61);
        var upperSpan = Math.Max(0, upperBottom - safeTop);
        var lowerSpan = Math.Max(0, safeBottom - lowerTop);
        if (lowerSpan <= 1)
        {
            return laneCount <= 1 ? safeTop : safeTop + upperSpan * lane / (laneCount - 1);
        }

        var upperLaneCount = Math.Clamp(
            (int)Math.Round(laneCount * upperSpan / Math.Max(1, upperSpan + lowerSpan)),
            1,
            Math.Max(1, laneCount - 1));
        if (lane < upperLaneCount)
        {
            return upperLaneCount <= 1 ? safeTop : safeTop + upperSpan * lane / (upperLaneCount - 1);
        }

        var lowerLane = lane - upperLaneCount;
        var lowerLaneCount = laneCount - upperLaneCount;
        return lowerLaneCount <= 1 ? lowerTop : lowerTop + lowerSpan * lowerLane / (lowerLaneCount - 1);
    }


    private void DrawChatBarrageText(
        ID2D1RenderTarget target,
        string text,
        IDWriteTextFormat? format,
        float x,
        float y,
        float width,
        float height,
        HudColor color,
        double alpha,
        OverlayChatTextEdgeStrength edgeStrength)
    {
        var normalizedStrength = OverlayDisplaySettings.NormalizeChatTextEdgeStrength(edgeStrength);
        if (normalizedStrength == OverlayChatTextEdgeStrength.Off)
        {
            DrawText(target, text, format, x, y, width, height, color, alpha, DrawTextOptions.Clip | DrawTextOptions.NoSnap);
            return;
        }

        var edge = HudColor.FromRgb(0, 0, 0);
        var edgeAlpha = alpha * (normalizedStrength switch
        {
            OverlayChatTextEdgeStrength.Light => 0.42,
            OverlayChatTextEdgeStrength.Strong => 0.9,
            _ => 0.68
        });
        var edgeOffset = normalizedStrength switch
        {
            OverlayChatTextEdgeStrength.Light => 0.45f,
            OverlayChatTextEdgeStrength.Strong => 1.0f,
            _ => 0.7f
        };
        var options = DrawTextOptions.Clip | DrawTextOptions.NoSnap;
        DrawText(target, text, format, x - edgeOffset, y, width, height, edge, edgeAlpha, options);
        DrawText(target, text, format, x + edgeOffset, y, width, height, edge, edgeAlpha, options);
        DrawText(target, text, format, x, y - edgeOffset, width, height, edge, edgeAlpha, options);
        DrawText(target, text, format, x, y + edgeOffset, width, height, edge, edgeAlpha, options);
        DrawText(target, text, format, x, y, width, height, color, alpha, options);
    }

    private float MeasureBarrageTextWidth(
        string value,
        IDWriteTextFormat? format,
        double fontSize,
        int formatRole,
        float minimum,
        float maximum)
    {
        var scale = (float)(OverlayDisplaySettings.NormalizeChatBarrageFontSize(fontSize) / 16d);
        var fallback = Math.Clamp(
            (float)OverlayDisplaySettings.EstimateChatBarrageTextWidth(value, fontSize),
            minimum * scale,
            maximum * scale);
        if (_writeFactory is null || format is null || string.IsNullOrEmpty(value))
        {
            return fallback;
        }

        return _chatBarrageTextMeasurementCache.GetOrAdd(
            value,
            (float)fontSize,
            formatRole,
            () =>
            {
                using var layout = _writeFactory.CreateTextLayout(
                    value,
                    format,
                    maximum * scale,
                    Math.Max(24, (float)fontSize + 10));
                return Math.Clamp(
                    layout.Metrics.WidthIncludingTrailingWhitespace + Math.Max(1, scale),
                    minimum * scale,
                    maximum * scale);
            });
    }
}

internal interface IOverlayBarrageAppearance
{
    HudColor NameColor { get; }
    /// <summary>Space reserved for the head mark and its gap, in pixels at a 16 px font size.</summary>
    float GetHeadWidth(bool isDirect);
    OverlayBarrageCaption? DirectCaption => null;
    void DrawHead(ID2D1RenderTarget target, in OverlayBarrageRow row);
    void DrawBreach(ID2D1RenderTarget target, in OverlayBarrageRow row);
}

internal readonly record struct OverlayBarrageCaption(string Text, HudColor Color);

/// <summary>EntrySeconds is positive infinity for a settled head when entry motion is suppressed.</summary>
internal readonly record struct OverlayBarrageRow(
    float X, float Y, float ViewportWidth, float FontSize, float Opacity,
    float EntrySeconds, HudColor SourceColor, bool IsDirect, int Seed)
{
    public float Scale => FontSize / 16;
}

internal static partial class OverlayBarrageAppearances
{
    public static IOverlayBarrageAppearance? Get(OverlayVisorAppearance appearance)
    {
        IOverlayBarrageAppearance? renderer = null;
        Resolve(appearance, ref renderer);
        return renderer;
    }

    internal static void ReleaseTarget(ID2D1RenderTarget target) => ReleaseTargetCore(target);

    static partial void Resolve(OverlayVisorAppearance appearance, ref IOverlayBarrageAppearance? renderer);
    static partial void ReleaseTargetCore(ID2D1RenderTarget target);
}
