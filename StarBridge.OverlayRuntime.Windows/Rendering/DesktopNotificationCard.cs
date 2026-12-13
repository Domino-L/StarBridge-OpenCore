namespace StarBridge.Desktop;

using StarBridge.HostRuntime.Notifications;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using SkiaSharp;
using Button = System.Windows.Controls.Button;
using Image = System.Windows.Controls.Image;
using Brush = System.Windows.Media.Brush;

/// <summary>Direction A projection. This same element is rendered by the native window and offline QA.</summary>
internal sealed class DesktopNotificationCard : Border
{
    internal static double PresentationHeight(DesktopNotification notice) =>
        notice.ExecHangar is {} hangar && notice.Preview != "hiddenDetails"
            ? 220 + (hangar.MonitoringEndsAt is not null ? 18 : 0) + (hangar.Mute is not null ? 26 : 0)
            : 170;
    private readonly Border _hover;
    private readonly bool _reduceMotion;
    private readonly TextBlock _hoverHint;
    private readonly string _idleHint, _pausedHint;

    internal DesktopNotificationCard(DesktopNotification notice, Action open, Action dismiss)
    {
        var light = notice.Appearance == "light";
        _reduceMotion = notice.ReduceMotion;
        var en = !notice.Locale.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var tw = notice.Locale is "zh-TW" or "zh-Hant";
        string Local(string cn, string traditional, string english) => en ? english : tw ? traditional : cn;
        var primary = Paint(light ? "#17242C" : "#E7EEF2");
        var secondary = Paint(light ? "#4A5B64" : "#93A4AE");
        var accent = Paint(light ? "#1768A3" : "#4CB2F5");
        var tone = notice.Test ? accent : Paint(light ? "#8A5700" : "#F5B544");
        var hidden = notice.Preview == "hiddenDetails";
        var title = notice.Test ? Local("测试提醒", "測試提醒", "Test notification")
            : hidden ? Local("你有新的提醒", "你有新的提醒", "You have a new notification")
            : Local("房间有新的待处理事项", "房間有新的待處理事項", "New room requests");
        var body = notice.Test ? Local("这是本机桌面提醒，不会产生未读或房间操作。", "這是本機桌面提醒，不會產生未讀或房間操作。", "This desktop test creates no unread items or room actions.")
            : hidden ? Local("打开应用查看。", "開啟應用程式查看。", "Open the app to view it.")
            : notice.Preview == "fullContent" ? Local($"新邀请 {notice.Invitations} · 新加入申请 {notice.Applications}", $"新邀請 {notice.Invitations} · 新加入申請 {notice.Applications}", $"Invitations: {notice.Invitations} · Join requests: {notice.Applications}")
            : Local("有新的房间邀请或加入申请。", "有新的房間邀請或加入申請。", "New room invitations or join requests.");
        if (notice.GroupInvitations > 0 && !notice.Test && !hidden) {
            // D389: group invitations have their own wording; room counts stay when both arrive.
            var groupsOnly = notice.Invitations + notice.Applications == 0;
            if (groupsOnly) title = Local("新的群邀请", "新的群邀請", "New group invitation");
            body = notice.Preview == "fullContent"
                ? groupsOnly
                    ? Local($"收到 {notice.GroupInvitations} 个群邀请", $"收到 {notice.GroupInvitations} 個群邀請", $"Group invitations: {notice.GroupInvitations}")
                    : body + Local($" · 群邀请 {notice.GroupInvitations}", $" · 群邀請 {notice.GroupInvitations}", $" · Group invitations: {notice.GroupInvitations}")
                : groupsOnly
                    ? Local("有新的群邀请。", "有新的群邀請。", "New group invitations.")
                    : Local("有新的房间请求或群邀请。", "有新的房間請求或群邀請。", "New room requests or group invitations.");
        }
        if (notice.FriendRequests > 0 && !hidden) {
            title = Local("新的好友申请", "新的好友申請", "New friend request");
            body = Local($"收到 {notice.FriendRequests} 条好友申请，请打开应用查看。", $"收到 {notice.FriendRequests} 則好友申請，請開啟應用程式查看。", $"You have {notice.FriendRequests} new friend requests. Open the app to review.");
        }
        if (notice.DirectMessage is { } direct && !hidden) {
            title = string.IsNullOrWhiteSpace(direct.Callsign)
                ? Local("收到新私信", "收到新私訊", "New direct message") : direct.Callsign;
            body = notice.Preview == "fullContent" ? direct.Text
                : Local("发来一条私信。", "傳來一則私訊。", "Sent you a direct message.");
            if (direct.Conversations > 1)
                body = Local($"{direct.Conversations} 个会话有新私信。", $"{direct.Conversations} 個對話有新私訊。", $"New messages in {direct.Conversations} conversations.");
        }
        if (notice.SpaceMessage is { } space && !hidden) {
            // D413: "name · new message"; the text only with full-content previews.
            title = string.IsNullOrWhiteSpace(space.Name)
                ? (space.Party ? Local("房间新消息", "房間新訊息", "New room message") : Local("群新消息", "群新訊息", "New group message"))
                : space.Name;
            body = notice.Preview == "fullContent" && !string.IsNullOrWhiteSpace(space.Text) ? space.Text
                : Local("有新消息。", "有新訊息。", "New message.");
        }
        if (notice.Trade is {} trade && !hidden) {
            title = trade.Title;
            body = trade.Body;
        }
        if (notice.Community is {} community && !hidden) {
            title = community.Name;
            var count = community.AnnouncementSummaryCount > 99 ? "99+" : community.AnnouncementSummaryCount.ToString(System.Globalization.CultureInfo.InvariantCulture);
            body = community.Announcement && community.AnnouncementSummaryCount > 0
                ? Local($"有 {count} 条新公告。", $"有 {count} 則新公告。",
                    community.AnnouncementSummaryCount == 1 ? "1 new announcement." : $"{count} new announcements.")
                : community.Announcement ? Local("有新公告。", "有新公告。", "New announcement.")
                : community.Management ? Local("有新的加入申请待处理。", "有新的加入申請待處理。", "New join requests need your review.")
                : notice.Preview == "fullContent" ? (string.IsNullOrWhiteSpace(community.Callsign) ? "" : community.Callsign + ": ") + community.Text
                : Local("有新的组织聊天消息。", "有新的組織聊天訊息。", "New organization chat message.");
        }
        if (notice.Reminder is { } reminder) {
            // Host-written and not personal: shown even with hidden details.
            title = reminder.Title;
            body = reminder.Body;
        }
        if (notice.GameIdentityMismatch && !hidden) {
            title = Local("游戏身份需要核对", "遊戲身分需要核對", "Review your game identity");
            body = Local("游戏身份与应用记录不一致，请打开应用核对。", "遊戲身分與應用程式記錄不一致，請開啟應用程式核對。", "Your game identity differs from the app record. Open the app to review.");
        }
        if (notice.ExecHangar is {} hangar && !hidden) {
            title = hangar.LeaveWarning ? Local("行政机库离场提醒", "行政機庫離場提醒", "Leave the executive hangar")
                : Local("行政机库提醒", "行政機庫提醒", "Executive hangar reminder");
            if (hangar.Test) title += Local(" · 测试", " · 測試", " · Test");
            if (hangar.LeaveWarning) tone = Paint(light ? "#B62F43" : "#F26D75");
            var time = hangar.Boundary.ToLocalTime().ToString("HH:mm:ss");
            body = hangar.AtOpen ? hangar.Opening ? Local("行政机库已开启。", "行政機庫已開啟。", "The executive hangar is open.")
                : Local("行政机库已关闭。", "行政機庫已關閉。", "The executive hangar is closed.")
                : hangar.Opening ? Local($"{time} 开启。", $"{time} 開啟。", $"Opens at {time}.")
                : Local($"{time} 关闭。", $"{time} 關閉。", $"Closes at {time}.");
            if (hangar.LeaveWarning) body = Local("行政机库即将消杀，请立即离开机库。", "行政機庫即將消殺，請立即離開機庫。", "Hangar clearance imminent. Leave the hangar now.");
        }
        if (notice.Activity is { } activity) {
            tone = Paint(activity.Kind switch {
                "Online" => light ? "#1768A3" : "#4CB2F5",
                "StartedGame" => light ? "#197844" : "#42CF7C",
                _ => light ? "#566670" : "#91A5B5"
            });
            title = notice.Test ? Local("测试玩家", "測試玩家", "Test player") :
                string.IsNullOrWhiteSpace(activity.Callsign) ? activity.GameId : activity.Callsign;
            var change = activity.Kind switch {
                "Online" => Local("已上线", "已上線", "is online"),
                "Offline" => Local("已离线", "已離線", "is offline"),
                "StartedGame" => Local("开始游戏", "開始遊戲", "started playing"),
                _ => Local("结束游戏", "結束遊戲", "stopped playing")
            };
            body = (string.IsNullOrWhiteSpace(activity.GameId) ? "" : "@" + activity.GameId + " · ") + change;
        }
        Width = 380; Height = PresentationHeight(notice);
        Background = Paint(light ? "#F5F8FA" : "#101A21");
        BorderBrush = Paint(light ? "#BAC9D1" : "#47606E"); BorderThickness = new(1); CornerRadius = new(9);
        SnapsToDevicePixels = true;
        var grid = new Grid { ClipToBounds = true };
        _hover = new Border { Background = Paint(light ? "#E9F0F5" : "#192A35"),
            BorderBrush = Paint(light ? "#7596AD" : "#7394A7"), BorderThickness = new(1),
            CornerRadius = new(8), IsHitTestVisible = false, Opacity = 0 };
        grid.Children.Add(_hover);
        grid.Children.Add(new NotificationBrandWatermark(light, 84));
        grid.Children.Add(new Border { Width = 3, Background = tone, HorizontalAlignment = HorizontalAlignment.Left, Margin = new(0,9,0,9) });
        var content = new Grid { Margin = new(17, 10, 12, 10) };
        content.RowDefinitions.Add(new() { Height = new(28) });
        content.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new() { Height = new(30) });
        var header = new DockPanel();
        var close = MakeButton("×", secondary, dismiss, light, close: true); close.Width = 28;
        close.Name = "DismissNotification";
        close.ToolTip = Local("收起提醒，不标为已读", "收起提醒，不標為已讀", "Dismiss without marking as read");
        AutomationProperties.SetName(close, close.ToolTip.ToString()); DockPanel.SetDock(close, Dock.Right); header.Children.Add(close);
        var brand = new Image { Width = 24, Height = 24, Margin = new(0,0,7,0), Stretch = Stretch.Uniform };
        // The 1254px brand master needs area filtering at notification size; default
        // low-quality sampling drops thin rays and turns the star into isolated pixels.
        RenderOptions.SetBitmapScalingMode(brand, BitmapScalingMode.HighQuality);
        var assemblyName = Uri.EscapeDataString(typeof(DesktopNotificationCard).Assembly.GetName().Name!);
        brand.Source = new BitmapImage(new Uri($"pack://application:,,,/{assemblyName};component/Assets/Brand/notification_mark_{(light ? "light" : "dark")}.png"));
        header.Children.Add(brand);
        header.Children.Add(Text(Local("星海舰桥", "星海艦橋", "StarBridge"), primary, 13, true));
        header.Children.Add(Text("  ·  " + (notice.Reminder is { } reminderLabel ? reminderLabel.Label : notice.Activity != null ? Local("玩家动态", "玩家動態", "Player activity") : notice.Test ? Local("当前设备", "目前裝置", "This device") : hidden ? Local("通知", "通知", "Notification") : notice.ExecHangar != null ? Local("行政机库", "行政機庫", "Executive hangar") : notice.GameIdentityMismatch ? Local("游戏身份", "遊戲身分", "Game identity") : notice.FriendRequests > 0 ? Local("好友申请", "好友申請", "Friend requests") : notice.DirectMessage != null ? Local("私信", "私訊", "Direct messages") : notice.SpaceMessage is { } spaceLabel ? (spaceLabel.Party ? Local("房间聊天", "房間聊天", "Room chat") : Local("群聊", "群聊", "Group chat")) : notice.Community is {} group ? (group.Announcement ? Local("公告", "公告", "Announcement") : group.SourceKind == OrganizationNotificationSourceKind.OfficialFleet ? Local("主舰队聊天", "主艦隊聊天", "Main fleet chat") : group.Management ? Local("管理待办", "管理待辦", "Management tasks") : Local("组织聊天", "組織聊天", "Organization chat")) : Local("房间", "房間", "Rooms")), secondary, 12));
        content.Children.Add(header);
        var text = new StackPanel { Margin = new(0,9,0,0) };
        text.Children.Add(Text(title, primary, 15, true));
        var detail = Text(body, secondary, 13); detail.TextWrapping = TextWrapping.Wrap; detail.LineHeight = 19;
        detail.LineStackingStrategy = LineStackingStrategy.BlockLineHeight; detail.MaxHeight = 38; detail.Margin = new(0,5,0,0);
        text.Children.Add(detail);
        var identity = new DockPanel { LastChildFill = true };
        if (!hidden && (notice.Activity is not null || notice.DirectMessage is { Conversations: 1 })) {
            var avatar = new Border { Name = "SenderAvatar", Width = 42, Height = 42, Margin = new(0,9,11,0),
                Background = Paint(light ? "#E0EAF0" : "#233743"), CornerRadius = new(6),
                VerticalAlignment = VerticalAlignment.Top, ClipToBounds = true };
            var avatarData = notice.Activity?.AvatarImageData ?? notice.DirectMessage?.AvatarImageData;
            var bitmap = PlayerAvatar(avatarData);
            notice.ReportDiagnostic(avatarData is null ? "avatarMissing" :
                bitmap is null ? "avatarDecodeFailed" : "avatarDecoded");
            avatar.Child = bitmap is null
                ? new TextBlock { Text = title.Length == 0 ? "?" : System.Globalization.StringInfo.GetNextTextElement(title),
                    Foreground = primary, FontSize = 18, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
                : new Image { Source = bitmap, Stretch = Stretch.UniformToFill };
            DockPanel.SetDock(avatar, Dock.Left); identity.Children.Add(avatar);
        }
        identity.Children.Add(notice.ExecHangar is {} liveHangar && !hidden
            ? new ExecHangarNotificationPanel(liveHangar, notice.Locale, light, primary, secondary, accent, notice.IsCurrent, dismiss) : text);
        Grid.SetRow(identity,1); content.Children.Add(identity);
        var footer = new DockPanel();
        var action = MakeButton(notice.Reminder != null ? Local("知道了", "知道了", "Got it")
            : notice.Activated == null || hidden ? Local("打开应用 →", "開啟應用程式 →", "Open app →")
            : notice.ExecHangar != null ? Local("查看倒计时 →", "查看倒計時 →", "View countdown →")
            : notice.GameIdentityMismatch ? Local("打开应用核对 →", "開啟應用程式核對 →", "Open app to review →")
            : notice.FriendRequests > 0 ? Local("查看好友申请 →", "查看好友申請 →", "View friend requests →")
            : notice.DirectMessage != null ? Local("查看私信 →", "查看私訊 →", "View direct messages →")
            : notice.SpaceMessage != null ? Local("查看群和房间 →", "查看群和房間 →", "View groups and rooms →")
            : notice.Community is { Announcement: true } ? Local("查看公告 →", "查看公告 →", "View announcements →")
            : notice.Community != null ? Local("查看组织 →", "查看組織 →", "View organizations →")
            : Local("查看房间提醒 →", "查看房間提醒 →", "View room reminders →"), accent, notice.Reminder != null ? dismiss : open, light);
        DockPanel.SetDock(action, Dock.Right); footer.Children.Add(action);
        _idleHint = Local("悬停暂停收起", "游標停留時暫停收起", "Hover to keep open");
        _pausedHint = notice.ExecHangar is not null ? Local("鼠标移开后收起", "滑鼠移開後收起", "Dismisses after you move away")
            : Local("已暂停自动收起", "已暫停自動收起", "Auto-dismiss paused");
        _hoverHint = Text(_idleHint, secondary, 11);
        footer.Children.Add(_hoverHint);
        Grid.SetRow(footer, 2); content.Children.Add(footer);
        grid.Children.Add(content); Child = grid;
        AutomationProperties.SetName(this, $"StarBridge. {title}. {body}");
        Cursor = System.Windows.Input.Cursors.Hand;
        MouseEnter += (_, _) => SetHovered(true);
        MouseLeave += (_, _) => SetHovered(false);
        MouseLeftButtonUp += (_, e) => { if (!e.Handled) { open(); e.Handled = true; } };
    }

    internal void SetHovered(bool hovered) {
        _hoverHint.Text = hovered ? _pausedHint : _idleHint;
        DesktopNotificationMotion.Fade(_hover, hovered ? 1 : 0, 100, DesktopNotificationMotion.Enabled(_reduceMotion));
    }

    internal static BitmapSource? PlayerAvatar(string? data)
    {
        // Match the authenticated directory's 512 KiB inline image contract.
        // Decoding remains thumbnail-sized below, independent of source size.
        if (data is null || data.Length > ((512 * 1024 + 2) / 3 * 4) + 24) return null;
        var comma = data.IndexOf(',');
        if (comma < 0 || data[..comma] is not ("data:image/png;base64" or "data:image/jpeg;base64" or "data:image/webp;base64")) return null;
        try {
            var raw = Convert.FromBase64String(data[(comma + 1)..]);
            if (raw.Length > 512 * 1024) return null;
            // WPF delegates WebP to optional Windows Imaging Component codecs.
            // Decode it with the already-bundled Skia runtime so a friend's
            // avatar does not become a letter on machines without that codec.
            var pixels = data[..comma] == "data:image/webp;base64" ? WebpThumbnail(raw) : raw;
            if (pixels is null) return null;
            using var bytes = new System.IO.MemoryStream(pixels);
            var image = new BitmapImage(); image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 84; image.StreamSource = bytes; image.EndInit(); image.Freeze(); return image;
        } catch { return null; }
    }

    private static byte[]? WebpThumbnail(byte[] bytes)
    {
        using var data = SKData.CreateCopy(bytes);
        using var codec = SKCodec.Create(data);
        if (codec is null || codec.Info.Width <= 0 || codec.Info.Height <= 0 ||
            codec.Info.Width > 8192 || codec.Info.Height > 8192 ||
            (long)codec.Info.Width * codec.Info.Height > 16_000_000) return null;
        using var bitmap = SKBitmap.Decode(data);
        if (bitmap is null) return null;
        using var image = SKImage.FromBitmap(bitmap);
        using var png = image.Encode(SKEncodedImageFormat.Png, 100);
        return png?.ToArray();
    }

    private static Brush Paint(string value) => new SolidColorBrush((System.Windows.Media.Color)System.Windows.Media.ColorConverter.ConvertFromString(value));
    private static TextBlock Text(string value, Brush brush, double size, bool emphasis = false) => new() {
        Text = value, Foreground = brush, FontSize = size, FontFamily = new("Segoe UI, Microsoft YaHei UI"),
        FontWeight = emphasis ? FontWeights.SemiBold : FontWeights.Normal, VerticalAlignment = VerticalAlignment.Center,
        TextTrimming = TextTrimming.CharacterEllipsis
    };
    internal static Button MakeButton(string text, Brush color, Action action, bool light, bool close = false)
    {
        var button = new Button { Content = text,
            BorderThickness = new(0), Padding = new(7,3,7,3), FontSize = 12, Focusable = false,
            Cursor = System.Windows.Input.Cursors.Hand };
        // Resting colours come from a style, not local values: a local Background or Foreground
        // outranks the template's hover and pressed triggers, so the hover would never show.
        var rest = new Style(typeof(Button));
        rest.Setters.Add(new Setter(Control.BackgroundProperty, Brushes.Transparent));
        rest.Setters.Add(new Setter(Control.ForegroundProperty, color));
        button.Style = rest;
        // Own the template completely: Windows' default button chrome paints a pale-blue hover.
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(5));
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        content.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);
        var template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        var hover = new Trigger { Property = UIElement.IsMouseOverProperty, Value = true };
        hover.Setters.Add(new Setter(Control.BackgroundProperty, Paint(close ? (light ? "#F6E0E0" : "#351A1C") : (light ? "#DDEAF2" : "#173348"))));
        hover.Setters.Add(new Setter(Control.ForegroundProperty, close ? Paint(light ? "#B62F43" : "#F26D75") : color));
        template.Triggers.Add(hover);
        var pressed = new Trigger { Property = System.Windows.Controls.Primitives.ButtonBase.IsPressedProperty, Value = true };
        pressed.Setters.Add(new Setter(Control.BackgroundProperty, Paint(close ? (light ? "#EFC5CA" : "#51272D") : (light ? "#C6DFEF" : "#244B64"))));
        template.Triggers.Add(pressed);
        button.Template = template;
        button.Click += (_, e) => { e.Handled = true; action(); };
        return button;
    }
}

/// <summary>One quiet brand stamp for native reminder cards, never a layout column or input target.</summary>
internal sealed class NotificationBrandWatermark : FrameworkElement
{
    // Cache the alpha mask once; use the approved logo's silhouette, not its bright colour palette.
    private static readonly Lazy<ImageBrush?> Mask = new(LoadMask);
    private static readonly Brush DarkInk = Ink(36, 138, 165, 183);
    private static readonly Brush LightInk = Ink(26, 55, 85, 103);
    private readonly bool _light;

    internal NotificationBrandWatermark(bool light, double size = 60)
    {
        _light = light;
        Name = "NotificationBrandWatermark";
        Width = Height = size;
        HorizontalAlignment = HorizontalAlignment.Right;
        VerticalAlignment = VerticalAlignment.Center;
        Margin = new(0, 0, 12, 0);
        IsHitTestVisible = false;
        Focusable = false;
        SnapsToDevicePixels = true;
    }

    protected override void OnRender(DrawingContext dc)
    {
        base.OnRender(dc);
        if (Mask.Value is not { } mask) return; // Optional decoration must never suppress a reminder.
        dc.PushOpacityMask(mask);
        dc.DrawRectangle(_light ? LightInk : DarkInk, null, new Rect(RenderSize));
        dc.Pop();
    }

    /// <summary>
    /// The passive cards' rule (activity and compact hangar cards, 86 px inside their border): a 60 px mark, right-aligned
    /// 12 px from the inner edge and vertically centred, whole. A card of another inner height scales size and inset alike.
    /// </summary>
    internal const double ReferenceInnerHeight = 86, ReferenceSize = 60, ReferenceInset = 12;
    internal static NotificationBrandWatermark ForCard(bool light, double innerHeight)
    {
        var scale = innerHeight / ReferenceInnerHeight;
        var mark = new NotificationBrandWatermark(light, Math.Round(ReferenceSize * scale));
        mark.Margin = new(0, 0, ReferenceInset * scale, 0);
        return mark;
    }

    // Pure decoration is not announced as a second logo or focusable control.
    protected override System.Windows.Automation.Peers.AutomationPeer? OnCreateAutomationPeer() => null;

    private static Brush Ink(byte alpha, byte red, byte green, byte blue)
    {
        var brush = new SolidColorBrush(System.Windows.Media.Color.FromArgb(alpha, red, green, blue));
        brush.Freeze(); return brush;
    }

    private static ImageBrush? LoadMask()
    {
        try {
            var assembly = Uri.EscapeDataString(typeof(NotificationBrandWatermark).Assembly.GetName().Name!);
            var image = new BitmapImage(); image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 192;
            image.UriSource = new Uri($"pack://application:,,,/{assembly};component/Assets/Brand/notification_mark_dark.png");
            image.EndInit(); image.Freeze();
            var mask = new ImageBrush(image) { Stretch = Stretch.Uniform };
            RenderOptions.SetBitmapScalingMode(mask, BitmapScalingMode.HighQuality);
            mask.Freeze(); return mask;
        }
        catch (Exception error) when (error is System.IO.IOException or InvalidOperationException or NotSupportedException or UriFormatException) {
            return null;
        }
    }
}
