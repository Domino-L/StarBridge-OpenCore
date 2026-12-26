using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Notifications;
using Brush = System.Windows.Media.Brush;
using Brushes = System.Windows.Media.Brushes;
using Color = System.Windows.Media.Color;

namespace StarBridge.Desktop;

public sealed partial class OverlayViewModel : System.ComponentModel.INotifyPropertyChanged
{
    // One receipt per active channel; the app-run record of shown announcements
    // (hashes only; no text survives a permission clear) is checked as well.
    // Empty/transient snapshots do not create a new notice.
    /// <summary>The chat channel of chat picked from several sources (NativeInformationOverlayRuntime.ProjectModules).</summary>
    internal const string MultiChatChannel = "multi-chat";
    private string? _communityNoticeChannel;
    private string? _communityNoticeReceipt;
    private OverlayAppearanceActivity _noticeAppearanceActivity;
    private readonly List<(string Source, OverlayAppearanceActivity Activity)> _chatAppearanceActivities = [];
    // Optional appearance metadata only. Content and source keys remain in the model.
    internal IReadOnlyList<OverlayAppearanceActivity> CommunicationAppearanceActivities =>
        _chatAppearanceActivities.Select(item => item.Activity).Append(_noticeAppearanceActivity)
            .Where(activity => activity.Sequence > 0).ToArray();
    private const double EventNotificationSlideDistance = 420;
    private const int ChatBarrageLaneCount = 12;
    private const int ChatMessageListHistoryCapacity = 100;
    private static readonly TimeSpan EventNotificationAnimationInterval = TimeSpan.FromMilliseconds(1000.0 / 60.0);
    private static readonly TimeSpan EventNotificationIdleInterval = TimeSpan.FromMilliseconds(120);
    private static readonly TimeSpan LocationEventMergeWindow = TimeSpan.FromSeconds(15);

    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(1) };
    private readonly DispatcherTimer _rosterRotationTimer = new();
    private readonly OverlayRosterRotationCursor _rosterRotationCursor = new();
    private readonly DispatcherTimer _eventNotificationTimer = new(DispatcherPriority.Render) { Interval = EventNotificationIdleInterval };
    private readonly Queue<PendingOverlayEventNotification> _pendingEventNotifications = new();
    // Visor overlay: teammate changes (server, ship, place) go through flood control.
    private readonly OverlayMemberChangeFlood _memberChangeFlood = new();
    private bool _memberChangeFloodEnabled;
    private const int MaximumPendingEventNotifications = 128;
    // where each member was when an arrival they were seen starting began waiting, and when (11-13; review R3)
    private readonly Dictionary<string, (string? Before, DateTimeOffset Since)> _locationBeforeArrival = new(StringComparer.OrdinalIgnoreCase);
    private static readonly TimeSpan PendingEventLifetime = TimeSpan.FromMinutes(2);
    private bool _showEventNotifications = true;
    private OverlayEventNotificationTypes _enabledEventTypes = OverlayEventNotificationTypes.All;
    private readonly System.Runtime.CompilerServices.ConditionalWeakTable<OverlayEventNotificationRow, Func<bool>> _eventValidity = new();
    private readonly Queue<PendingCommunicationEvent> _pendingCommunicationEvents = new();
    private readonly Queue<PendingOverlayChatMessage<OverlayChatMessage>> _pendingChatMessages = new();
    private const int MaximumPendingChatMessages = 128;
    private static readonly TimeSpan PendingChatLifetime = TimeSpan.FromMinutes(2);
    private readonly Dictionary<string, OverlayGameEventPlayerState> _gameEventPlayerStates = new(StringComparer.OrdinalIgnoreCase);
    private int _noticeSecondsRemaining;
    private int _communicationEventDurationSeconds = 5;
    private string _lastCommandNoticeSignature = "";
    private int _eventNotificationPulse;
    private int _eventNotificationAnimationFrame;
    private int _chatPulse;
    private int _chatAnimationFrame;
    private double _eventNotificationDurationSeconds = 3;
    private int _eventNotificationMaxVisibleCount = OverlayDisplaySettings.Default.EventNotificationMaxVisibleCount;
    private bool _eventNotificationPinImportant = OverlayDisplaySettings.Default.EventNotificationPinImportant;
    private OverlayEventNotificationSide _eventNotificationSide = OverlayDisplaySettings.Default.EventNotificationSide;
    private double _eventNotificationAnimationScale = 1;
    private double _eventEnterDurationMs = 430;
    private double _eventExitDurationMs = 320;
    private OverlayEventNotificationDurationOverrides _eventNotificationDurations = OverlayDisplaySettings.Default.EventNotificationDurations;
    private OverlayAnimationFrameRate _animationFrameRate = OverlayDisplaySettings.Default.AnimationFrameRate;
    private string _chatChannelId = "";
    private string _chatSettingsSignature = "";
    private readonly Dictionary<string, long> _chatLastSequences = new(StringComparer.Ordinal);
    private bool _chatInitialized;
    private OverlayChatDisplayMode _chatDisplayMode = OverlayDisplaySettings.Default.ChatDisplayMode;
    private OverlayChatSide _chatSide = OverlayDisplaySettings.Default.ChatSide;
    private int _chatMaxVisibleCount = OverlayDisplaySettings.Default.ChatMaxVisibleCount;
    private double _chatDurationSeconds = OverlayDisplaySettings.Default.ChatDurationSeconds;
    private double _chatBarrageViewportWidth = 1920;
    private string _chatTitle = "";
    private OverlayDisplaySettings _chatSettings = OverlayDisplaySettings.Default;
    private bool _chatZh = true;
    private bool _eventNotificationConnectionQueued;
    private bool _gameEventSnapshotInitialized;
    private OverlaySceneKind? _gameEventSnapshotSceneKind;
    private string _lastGameEventLocalShard = "";
    private OverlayGameEventFleetState _gameEventFleetState = OverlayGameEventFleetState.Empty;
    private OverlayAuthorizedRoster _authorizedRoster = new([]);
    private OverlayRosterSelectionSettings _rosterSelectionSettings = OverlayRosterSelectionSettings.Default;
    private OverlayDisplaySettings _rosterDisplaySettings = OverlayDisplaySettings.Default;
    private string _rosterLanguage = "zh";
    private string _rosterLocalShard = "";
    private bool _rosterOfficialFleet;
    private bool _rosterRequiresRuntimeIdentity;
    private string? _rosterViewerPreferenceKey;
    internal string? OfficialFleetSameServerSummary => _rosterOfficialFleet ? SquadStatusFocusLine : null;
    private double _memberPanelHeight = 440;
    private string _fleetNoticeTitle = "";
    private string _squadsTitle = "";
    private string _membersTitle = "";
    private string _hotkeyToggleLabel = "";
    private string _fleetNotice = "";
    private Visibility _squadsVisibility = Visibility.Visible;
    private Visibility _membersVisibility = Visibility.Visible;
    private Visibility _squadStatusCompactVisibility = Visibility.Visible;
    private Visibility _squadStatusDetailVisibility = Visibility.Collapsed;
    private Visibility _fleetOverviewVisibility = Visibility.Visible;
    private Visibility _fleetOverviewFocusVisibility = Visibility.Collapsed;
    private Visibility _partyOverviewVisibility = Visibility.Collapsed;
    private Visibility _overviewLocationPlaceholderVisibility = Visibility.Collapsed;
    private Visibility _overviewLocationsHorizontalVisibility = Visibility.Collapsed;
    private Visibility _overviewLocationsVerticalVisibility = Visibility.Collapsed;
    private IReadOnlyList<OverlayOverviewLocationCount> _overviewTopLocations = [];
    private OverlayOverviewFacts? _overviewFacts;
    private int? _roomSameServerCount;
    internal int? RoomSameServerCount
    {
        get => _roomSameServerCount;
        private set => SetProperty(ref _roomSameServerCount, value);
    }
    private IReadOnlyList<OverlayOverviewLocationCount> _overviewVisibleLocations = [];
    private string _overviewLocationPlaceholder = "";
    private string _overviewLocationPlaceholderMetric = "";
    private double _overviewPanelWidth = OverlayOverviewLocationLayout.HorizontalThreshold;
    private double _overviewPanelHeight = 200;
    private Visibility _memberStatusVisibility = Visibility.Visible;
    private int _memberLocationColumn = 2;
    private int _memberLocationColumnSpan = 1;
    private GridLength _memberNameColumnWidth = new(1, GridUnitType.Star);
    private GridLength _memberStatusColumnWidth = new(OverlayDisplaySettings.MemberStatusColumnPixelWidth);
    private GridLength _memberLocationColumnWidth = new(1, GridUnitType.Star);
    private string _squadStatusPrimaryName = "";
    private string _squadStatusSummary = "";
    private string _squadStatusServerSummary = "";
    private string _squadStatusFocusLine = "";
    private string _squadStatusSecondaryLine = "";
    private Brush _squadStatusBrush = new SolidColorBrush(Color.FromRgb(83, 190, 255));
    private bool _showNotice = true;
    private double _overlayOpacity = 0.85;
    private double _eventNotificationTextOpacity = 1.0;
    private double _eventNotificationBackgroundOpacity = 1.0;
    private double _eventNotificationDecorationOpacity = 1.0;
    private Brush _panelBackgroundBrush = new SolidColorBrush(Color.FromArgb(176, 5, 10, 17));
    private Brush _panelBorderBrush = new SolidColorBrush(Color.FromRgb(69, 174, 255));
    private Brush _titleBrush = new SolidColorBrush(Color.FromRgb(83, 190, 255));
    private Brush _textBrush = new SolidColorBrush(Color.FromRgb(235, 247, 255));
    private Brush _mutedBrush = new SolidColorBrush(Color.FromRgb(142, 187, 220));
    private Brush _alertBrush = new SolidColorBrush(Color.FromRgb(255, 240, 0));
    private Brush _iconBackgroundBrush = new SolidColorBrush(Color.FromRgb(4, 16, 28));
    private Brush _onlineBrush = new SolidColorBrush(Color.FromRgb(121, 255, 158));
    private Brush _offlineBrush = new SolidColorBrush(Color.FromRgb(255, 105, 105));
    private Brush _crosshairBrush = new SolidColorBrush(Color.FromRgb(235, 247, 255));
    private Brush _crosshairAlertBrush = new SolidColorBrush(Color.FromRgb(255, 240, 0));
    private Visibility _crosshairVisibility = Visibility.Collapsed;
    private Visibility _simpleCrosshairVisibility = Visibility.Collapsed;
    private Visibility _techCrosshairVisibility = Visibility.Collapsed;
    private double _crosshairSize = 96;
    private double _crosshairOpacity = 0.85;
    private Visibility _crosshairCenterMarkVisibility = Visibility.Visible;
    private double _crosshairOutlineOpacity;
    private double _simpleCrosshairStrokeThickness = 2;
    private double _simpleCrosshairDotSize = 4;
    private double _simpleCrosshairNegativeFar = 10;
    private double _simpleCrosshairNegativeNear = 34;
    private double _simpleCrosshairPositiveNear = 62;
    private double _simpleCrosshairPositiveFar = 86;
    private double _techCrosshairStrokeThickness = 1.6;
    private double _techCrosshairThinStrokeThickness = 1.2;
    private double _techCrosshairCornerStrokeThickness = 1.2;
    private double _techCrosshairMainNegativeFar = 18;
    private double _techCrosshairMainNegativeNear = 48;
    private double _techCrosshairMainPositiveNear = 94;
    private double _techCrosshairMainPositiveFar = 124;
    private double _techCrosshairCenterMarkSize = 12;
    private string _techCrosshairCenterMarkData = "M54,71 L66,71 M76,71 L88,71 M71,54 L71,66 M71,76 L71,88";

    internal OverlayViewModel(
        OverlayAuthorizedRoster roster,
        OverlayDisplaySettings settings,
        OverlayRosterSelectionSettings rosterSelectionSettings,
        string language,
        bool hasFleet,
        OverlayCommandState commandState,
        PlayerPresenceKind localPresence,
        string localShard,
        OverlaySceneContext? sceneContext = null,
        IEnumerable<OverlayChatMessage>? chatMessages = null,
        OverlayModulePresentation? modules = null,
        GlobalQuietRuntime? quiet = null)
    {
        _quiet = quiet;
        Refresh(
            roster,
            settings,
            rosterSelectionSettings,
            language,
            hasFleet,
            commandState,
            localPresence,
            localShard,
            sceneContext,
            chatMessages,
            modules);

        InitializeTimers();
    }

    private void InitializeTimers()
    {
        _rosterRotationTimer.Tick += (_, _) => AdvanceMemberPage();
        _timer.Tick += (_, _) =>
        {
            if (_noticeSecondsRemaining > 0)
            {
                _noticeSecondsRemaining--;
                OnChanged(nameof(NoticeTimerLabel));
                OnChanged(nameof(NotificationVisibility));
            }

            if (_noticeSecondsRemaining <= 0 && !PromotePendingCommunicationEvent())
            {
                _timer.Stop();
            }
        };
        _eventNotificationTimer.Tick += (_, _) =>
        {
            var now = DateTimeOffset.Now;
            TickEventNotifications(now);
            TickChatMessages(now);
        };
    }

    public event System.ComponentModel.PropertyChangedEventHandler? PropertyChanged;

    public ObservableCollection<OverlaySquadRow> Squads { get; } = [];

    public ObservableCollection<OverlaySquadRow> CompactSquads { get; } = [];

    public ObservableCollection<OverlayMemberRow> Members { get; } = [];

    public ObservableCollection<OverlayEventNotificationRow> EventNotifications { get; } = [];

    public ObservableCollection<OverlayEventNotificationRow> ChatMessages { get; } = [];

    public string FleetNoticeTitle
    {
        get => _fleetNoticeTitle;
        private set => SetProperty(ref _fleetNoticeTitle, value);
    }

    public string SquadsTitle
    {
        get => _squadsTitle;
        private set => SetProperty(ref _squadsTitle, value);
    }

    public string MembersTitle
    {
        get => _membersTitle;
        private set => SetProperty(ref _membersTitle, value);
    }

    public string HotkeyToggleLabel
    {
        get => _hotkeyToggleLabel;
        private set => SetProperty(ref _hotkeyToggleLabel, value);
    }

    public string FleetNotice
    {
        get => _fleetNotice;
        private set => SetProperty(ref _fleetNotice, value);
    }

    public Visibility SquadsVisibility
    {
        get => _squadsVisibility;
        private set => SetProperty(ref _squadsVisibility, value);
    }

    public Visibility MembersVisibility
    {
        get => _membersVisibility;
        private set => SetProperty(ref _membersVisibility, value);
    }

    public Visibility SquadStatusCompactVisibility
    {
        get => _squadStatusCompactVisibility;
        private set => SetProperty(ref _squadStatusCompactVisibility, value);
    }

    public Visibility SquadStatusDetailVisibility
    {
        get => _squadStatusDetailVisibility;
        private set => SetProperty(ref _squadStatusDetailVisibility, value);
    }

    public Visibility FleetOverviewVisibility
    {
        get => _fleetOverviewVisibility;
        private set => SetProperty(ref _fleetOverviewVisibility, value);
    }

    public Visibility PartyOverviewVisibility
    {
        get => _partyOverviewVisibility;
        private set => SetProperty(ref _partyOverviewVisibility, value);
    }

    public Visibility FleetOverviewFocusVisibility
    {
        get => _fleetOverviewFocusVisibility;
        private set => SetProperty(ref _fleetOverviewFocusVisibility, value);
    }

    public Visibility OverviewLocationPlaceholderVisibility
    {
        get => _overviewLocationPlaceholderVisibility;
        private set => SetProperty(ref _overviewLocationPlaceholderVisibility, value);
    }

    public Visibility OverviewLocationsHorizontalVisibility
    {
        get => _overviewLocationsHorizontalVisibility;
        private set => SetProperty(ref _overviewLocationsHorizontalVisibility, value);
    }

    public Visibility OverviewLocationsVerticalVisibility
    {
        get => _overviewLocationsVerticalVisibility;
        private set => SetProperty(ref _overviewLocationsVerticalVisibility, value);
    }

    public IReadOnlyList<OverlayOverviewLocationCount> OverviewTopLocations
    {
        get => _overviewTopLocations;
        private set => SetProperty(ref _overviewTopLocations, value);
    }

    public OverlayOverviewFacts? OverviewFacts
    {
        get => _overviewFacts;
        private set => SetProperty(ref _overviewFacts, value);
    }

    /// <summary>Every member's realtime state is unknown (the read went stale); the visor says "实时状态未知" too.</summary>
    internal bool RealtimeStatusUnknown
    {
        get => _realtimeStatusUnknown;
        private set => SetProperty(ref _realtimeStatusUnknown, value);
    }
    private bool _realtimeStatusUnknown;

    public IReadOnlyList<OverlayOverviewLocationCount> OverviewVisibleLocations
    {
        get => _overviewVisibleLocations;
        private set => SetProperty(ref _overviewVisibleLocations, value);
    }

    public string OverviewLocationPlaceholder
    {
        get => _overviewLocationPlaceholder;
        private set => SetProperty(ref _overviewLocationPlaceholder, value);
    }

    public string OverviewLocationPlaceholderMetric
    {
        get => _overviewLocationPlaceholderMetric;
        private set => SetProperty(ref _overviewLocationPlaceholderMetric, value);
    }

    public string SquadStatusPrimaryName
    {
        get => _squadStatusPrimaryName;
        private set => SetProperty(ref _squadStatusPrimaryName, value);
    }

    public string SquadStatusSummary
    {
        get => _squadStatusSummary;
        private set => SetProperty(ref _squadStatusSummary, value);
    }

    public string SquadStatusServerSummary
    {
        get => _squadStatusServerSummary;
        private set => SetProperty(ref _squadStatusServerSummary, value);
    }

    public string SquadStatusFocusLine
    {
        get => _squadStatusFocusLine;
        private set => SetProperty(ref _squadStatusFocusLine, value);
    }

    public string SquadStatusSecondaryLine
    {
        get => _squadStatusSecondaryLine;
        private set => SetProperty(ref _squadStatusSecondaryLine, value);
    }

    public Brush SquadStatusBrush
    {
        get => _squadStatusBrush;
        private set => SetProperty(ref _squadStatusBrush, value);
    }

    public Visibility MemberStatusVisibility
    {
        get => _memberStatusVisibility;
        private set => SetProperty(ref _memberStatusVisibility, value);
    }

    public int MemberLocationColumn
    {
        get => _memberLocationColumn;
        private set => SetProperty(ref _memberLocationColumn, value);
    }

    public int MemberLocationColumnSpan
    {
        get => _memberLocationColumnSpan;
        private set => SetProperty(ref _memberLocationColumnSpan, value);
    }

    public GridLength MemberNameColumnWidth
    {
        get => _memberNameColumnWidth;
        private set => SetProperty(ref _memberNameColumnWidth, value);
    }

    public GridLength MemberStatusColumnWidth
    {
        get => _memberStatusColumnWidth;
        private set => SetProperty(ref _memberStatusColumnWidth, value);
    }

    public GridLength MemberLocationColumnWidth
    {
        get => _memberLocationColumnWidth;
        private set => SetProperty(ref _memberLocationColumnWidth, value);
    }

    public double OverlayOpacity
    {
        get => _overlayOpacity;
        private set => SetProperty(ref _overlayOpacity, value);
    }

    public double EventNotificationTextOpacity
    {
        get => _eventNotificationTextOpacity;
        private set => SetProperty(ref _eventNotificationTextOpacity, value);
    }

    public double EventNotificationBackgroundOpacity
    {
        get => _eventNotificationBackgroundOpacity;
        private set => SetProperty(ref _eventNotificationBackgroundOpacity, value);
    }

    public double EventNotificationDecorationOpacity
    {
        get => _eventNotificationDecorationOpacity;
        private set => SetProperty(ref _eventNotificationDecorationOpacity, value);
    }

    public Brush PanelBackgroundBrush
    {
        get => _panelBackgroundBrush;
        private set => SetProperty(ref _panelBackgroundBrush, value);
    }

    public Brush PanelBorderBrush
    {
        get => _panelBorderBrush;
        private set => SetProperty(ref _panelBorderBrush, value);
    }

    public Brush TitleBrush
    {
        get => _titleBrush;
        private set => SetProperty(ref _titleBrush, value);
    }

    public Brush TextBrush
    {
        get => _textBrush;
        private set => SetProperty(ref _textBrush, value);
    }

    public Brush MutedBrush
    {
        get => _mutedBrush;
        private set => SetProperty(ref _mutedBrush, value);
    }

    public Brush AlertBrush
    {
        get => _alertBrush;
        private set => SetProperty(ref _alertBrush, value);
    }

    public Brush IconBackgroundBrush
    {
        get => _iconBackgroundBrush;
        private set => SetProperty(ref _iconBackgroundBrush, value);
    }

    public Brush OnlineBrush
    {
        get => _onlineBrush;
        private set => SetProperty(ref _onlineBrush, value);
    }

    public Brush OfflineBrush
    {
        get => _offlineBrush;
        private set => SetProperty(ref _offlineBrush, value);
    }

    public Brush CrosshairBrush
    {
        get => _crosshairBrush;
        private set => SetProperty(ref _crosshairBrush, value);
    }

    public Brush CrosshairAlertBrush
    {
        get => _crosshairAlertBrush;
        private set => SetProperty(ref _crosshairAlertBrush, value);
    }

    public Visibility CrosshairVisibility
    {
        get => _crosshairVisibility;
        private set => SetProperty(ref _crosshairVisibility, value);
    }

    public Visibility SimpleCrosshairVisibility
    {
        get => _simpleCrosshairVisibility;
        private set => SetProperty(ref _simpleCrosshairVisibility, value);
    }

    public Visibility TechCrosshairVisibility
    {
        get => _techCrosshairVisibility;
        private set => SetProperty(ref _techCrosshairVisibility, value);
    }

    public double CrosshairSize
    {
        get => _crosshairSize;
        private set => SetProperty(ref _crosshairSize, value);
    }

    public double CrosshairOpacity
    {
        get => _crosshairOpacity;
        private set => SetProperty(ref _crosshairOpacity, value);
    }

    public Visibility CrosshairCenterMarkVisibility
    {
        get => _crosshairCenterMarkVisibility;
        private set => SetProperty(ref _crosshairCenterMarkVisibility, value);
    }

    public double CrosshairOutlineOpacity
    {
        get => _crosshairOutlineOpacity;
        private set => SetProperty(ref _crosshairOutlineOpacity, value);
    }

    public double SimpleCrosshairStrokeThickness
    {
        get => _simpleCrosshairStrokeThickness;
        private set => SetProperty(ref _simpleCrosshairStrokeThickness, value);
    }

    public double SimpleCrosshairDotSize
    {
        get => _simpleCrosshairDotSize;
        private set => SetProperty(ref _simpleCrosshairDotSize, value);
    }

    public double SimpleCrosshairNegativeFar
    {
        get => _simpleCrosshairNegativeFar;
        private set => SetProperty(ref _simpleCrosshairNegativeFar, value);
    }

    public double SimpleCrosshairNegativeNear
    {
        get => _simpleCrosshairNegativeNear;
        private set => SetProperty(ref _simpleCrosshairNegativeNear, value);
    }

    public double SimpleCrosshairPositiveNear
    {
        get => _simpleCrosshairPositiveNear;
        private set => SetProperty(ref _simpleCrosshairPositiveNear, value);
    }

    public double SimpleCrosshairPositiveFar
    {
        get => _simpleCrosshairPositiveFar;
        private set => SetProperty(ref _simpleCrosshairPositiveFar, value);
    }

    public double TechCrosshairStrokeThickness
    {
        get => _techCrosshairStrokeThickness;
        private set => SetProperty(ref _techCrosshairStrokeThickness, value);
    }

    public double TechCrosshairThinStrokeThickness
    {
        get => _techCrosshairThinStrokeThickness;
        private set => SetProperty(ref _techCrosshairThinStrokeThickness, value);
    }

    public double TechCrosshairCornerStrokeThickness
    {
        get => _techCrosshairCornerStrokeThickness;
        private set => SetProperty(ref _techCrosshairCornerStrokeThickness, value);
    }

    public double TechCrosshairMainNegativeFar
    {
        get => _techCrosshairMainNegativeFar;
        private set => SetProperty(ref _techCrosshairMainNegativeFar, value);
    }

    public double TechCrosshairMainNegativeNear
    {
        get => _techCrosshairMainNegativeNear;
        private set => SetProperty(ref _techCrosshairMainNegativeNear, value);
    }

    public double TechCrosshairMainPositiveNear
    {
        get => _techCrosshairMainPositiveNear;
        private set => SetProperty(ref _techCrosshairMainPositiveNear, value);
    }

    public double TechCrosshairMainPositiveFar
    {
        get => _techCrosshairMainPositiveFar;
        private set => SetProperty(ref _techCrosshairMainPositiveFar, value);
    }

    public double TechCrosshairCenterMarkSize
    {
        get => _techCrosshairCenterMarkSize;
        private set => SetProperty(ref _techCrosshairCenterMarkSize, value);
    }

    public string TechCrosshairCenterMarkData
    {
        get => _techCrosshairCenterMarkData;
        private set => SetProperty(ref _techCrosshairCenterMarkData, value);
    }

    public string NoticeTimerLabel => $"{_noticeSecondsRemaining}s";

    public Visibility NotificationVisibility => _showNotice && (_noticeSecondsRemaining > 0 || ModuleEmptyStates.Notice is not null)
        ? Visibility.Visible
        : Visibility.Collapsed;

    public Visibility EventNotificationVisibility => EventNotifications.Count > 0 || ModuleEmptyStates.Events is not null
        ? Visibility.Visible
        : Visibility.Collapsed;

    public int EventNotificationPulse
    {
        get => _eventNotificationPulse;
        private set => SetProperty(ref _eventNotificationPulse, value);
    }

    public int EventNotificationAnimationFrame
    {
        get => _eventNotificationAnimationFrame;
        private set => SetProperty(ref _eventNotificationAnimationFrame, value);
    }

    public Visibility ChatVisibility => ChatMessages.Count > 0 || ModuleEmptyStates.Chat is not null
        ? Visibility.Visible
        : Visibility.Collapsed;

    public string ChatTitle
    {
        get => _chatTitle;
        private set => SetProperty(ref _chatTitle, value);
    }

    public OverlayChatDisplayMode ChatDisplayMode => _chatDisplayMode;

    public OverlayChatSide ChatSide => _chatSide;

    public int ChatPulse
    {
        get => _chatPulse;
        private set => SetProperty(ref _chatPulse, value);
    }

    public int ChatAnimationFrame
    {
        get => _chatAnimationFrame;
        private set => SetProperty(ref _chatAnimationFrame, value);
    }

    public int EventNotificationVisibleLimit => _eventNotificationMaxVisibleCount;

    public int PendingEventNotificationCount => _pendingEventNotifications.Count;

    public bool HasActiveEventNotificationMotion => EventNotifications.Any(notification => notification.IsAnimating);

    public void HoldEventNotificationsForStartupReveal(double minimumHoldMs)
    {
        if (EventNotifications.Count == 0)
        {
            return;
        }

        var holdUntil = DateTimeOffset.Now.AddMilliseconds(Math.Max(0, minimumHoldMs));
        var changed = false;
        foreach (var notification in EventNotifications)
        {
            if (!notification.IsExiting &&
                notification.ExpiresAt < holdUntil)
            {
                notification.ExpiresAt = holdUntil;
                changed = true;
            }
        }

        if (changed)
        {
            RefreshEventNotificationTimer();
        }
    }

    public void ReplayEventNotificationsEnter()
    {
        if (EventNotifications.Count == 0)
        {
            return;
        }

        var now = DateTimeOffset.Now;
        var slideOffset = ResolveEventNotificationSlideOffset();
        var replayed = false;
        foreach (var notification in EventNotifications)
        {
            if (notification.IsExiting)
            {
                continue;
            }

            var expiresAt = now.AddSeconds(ResolveEventNotificationDuration(notification.EventType));
            if (notification.ExpiresAt < expiresAt)
            {
                notification.ExpiresAt = expiresAt;
            }

            if (_animationFrameRate != OverlayAnimationFrameRate.Off)
            {
                notification.BeginEnter(now, slideOffset);
            }
            replayed = true;
        }

        if (!replayed)
        {
            return;
        }

        EventNotificationPulse++;
        OnChanged(nameof(EventNotificationVisibility));
        RefreshEventNotificationTimer();
    }

    private OverlayModulePresentation? _lastModules;
    internal OverlayModuleSourceLabels ModuleSourceLabels => OverlayModuleSourceLabels.From(_lastModules);
    internal OverlayModuleEmptyStates ModuleEmptyStates => OverlayModuleEmptyStates.From(_lastModules);

    internal void RefreshModules(OverlayModulePresentation modules, OverlayDisplaySettings settings,
        OverlayRosterSelectionSettings roster, string language, PlayerPresenceKind localPresence, string localShard)
    {
        Refresh(new(modules.Members.Scene.Players), settings, roster, language,
            modules.Members.Scene.HasContent, modules.Notice.Command, localPresence, localShard,
            modules.Members.Scene.Context, modules.Chat.Chat, modules);
    }

    internal void Refresh(
        OverlayAuthorizedRoster roster,
        OverlayDisplaySettings settings,
        OverlayRosterSelectionSettings rosterSelectionSettings,
        string language,
        bool hasFleet,
        OverlayCommandState commandState,
        PlayerPresenceKind localPresence,
        string localShard,
        OverlaySceneContext? sceneContext = null,
        IEnumerable<OverlayChatMessage>? chatMessages = null,
        OverlayModulePresentation? modules = null)
    {
        ArgumentNullException.ThrowIfNull(roster);
        if (modules is not null)
        {
            if (_lastModules is not null && _lastModules.ScopeKey != modules.ScopeKey) ClearAuthorizedContent();
            if (_lastModules?.Notice.Identity != modules.Notice.Identity || _lastModules is null)
            {
                _liveCommunicationEvent = null;
                _pendingCommunicationEvents.Clear();
                _noticeSecondsRemaining = 0;
                _lastCommandNoticeSignature = "";
                _noticeAppearanceActivity = default;
                FleetNoticeTitle = "";
                FleetNotice = "";
                _timer.Stop();
            }
            if (_lastModules?.Chat.Identity != modules.Chat.Identity) ResetChatState();
            if (_lastModules?.Events.Identity != modules.Events.Identity || _lastModules is null)
            {
                RemoveEventNotifications(row => !row.IsDeviceLocal, pending => !pending.IsDeviceLocal);
                _gameEventSnapshotInitialized = false;
                _gameEventSnapshotSceneKind = null;
                _gameEventPlayerStates.Clear();
                _memberChangeFlood.Reset();
                _gameEventFleetState = OverlayGameEventFleetState.Empty;
                _lastGameEventLocalShard = "";
            }
        }
        else if (_lastModules is not null) ClearAuthorizedContent(preserveDeviceLocalEvents: true);
        _lastModules = modules;
        _authorizedRoster = roster;
        _rosterSelectionSettings = rosterSelectionSettings.Normalize();
        var effectiveSceneContext = sceneContext ?? OverlaySceneContext.Fleet(settings.ScenePreference);
        if (_rosterRotationCursor.ApplyContext(_rosterSelectionSettings, effectiveSceneContext.Kind))
            _memberPaging.Reset();
        _rosterDisplaySettings = settings;
        _rosterLanguage = language;
        _rosterOfficialFleet = effectiveSceneContext.SharedFieldsOnly;
        _rosterRequiresRuntimeIdentity = _rosterOfficialFleet &&
            OfficialFleetOverlayRealtime.UsesRuntimeIdentity(effectiveSceneContext, roster.Members);
        _rosterViewerPreferenceKey = effectiveSceneContext.ViewerPreferenceKey;
        _rosterLocalShard = _rosterOfficialFleet
            ? OfficialFleetOverlayRealtime.ViewerShard(roster.Members, _rosterViewerPreferenceKey, localPresence,
                localShard, _rosterRequiresRuntimeIdentity) ?? ""
            : localShard;
        _observeMemberChanges = true;

        RefreshCore(
            roster.Members,
            settings,
            language,
            hasFleet,
            commandState,
            localPresence,
            localShard,
            effectiveSceneContext,
            chatMessages,
            modules);
        RefreshMembersFromAuthorizedRoster();
        var detailChanged = false;
        foreach (var notification in EventNotifications)
            if (!notification.IsExiting && notification.ExpiresAt > DateTimeOffset.Now &&
                (!_eventValidity.TryGetValue(notification, out var valid) || valid()))
                detailChanged |= notification.RefreshCurrentDetail(modules is null ? roster.EventMembers :
                    new OverlayAuthorizedRoster(modules.Events.Scene.Players).EventMembers);
        if (detailChanged) EventNotificationAnimationFrame++;
    }

    public void ApplyMemberViewport(double panelHeight)
    {
        var normalized = double.IsFinite(panelHeight) ? Math.Max(0, panelHeight) : 0;
        if (Math.Abs(_memberPanelHeight - normalized) < 0.5)
        {
            return;
        }

        _memberPanelHeight = normalized;
        RefreshMembersFromAuthorizedRoster();
    }

    private void RefreshCore(
        IEnumerable<PlayerRow> players,
        OverlayDisplaySettings settings,
        string language,
        bool hasFleet,
        OverlayCommandState commandState,
        PlayerPresenceKind localPresence,
        string localShard,
        OverlaySceneContext? sceneContext = null,
        IEnumerable<OverlayChatMessage>? chatMessages = null,
        OverlayModulePresentation? modules = null)
    {
        sceneContext ??= OverlaySceneContext.Fleet(settings.ScenePreference);
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var playerArray = players.ToArray();
        _showNotice = settings.ShowNotice;
        _communicationEventDurationSeconds = (int)Math.Ceiling(
            OverlayDisplaySettings.NormalizeCommunicationEventDuration(settings.CommunicationEventDurationSeconds));
        if (!_showNotice)
        {
            _noticeAppearanceActivity = default;
            _pendingCommunicationEvents.Clear();
            _noticeSecondsRemaining = 0;
            _lastCommandNoticeSignature = "";
            // Dropped before it showed: turning notices back on may show it; the app-run record
            // still holds back an announcement that reached the screen.
            _communityNoticeReceipt = null;
            _timer.Stop();
            OnChanged(nameof(NotificationVisibility));
        }
        OverlayOpacity = 1.0;
        EventNotificationTextOpacity = OverlayLayoutItem.NormalizeTextOpacity(settings.EventNotificationTextOpacity);
        EventNotificationBackgroundOpacity = OverlayLayoutItem.NormalizeBackgroundOpacity(settings.EventNotificationBackgroundOpacity);
        EventNotificationDecorationOpacity = OverlayLayoutItem.NormalizeDecorationOpacity(settings.EventNotificationDecorationOpacity);
        ApplyTheme(settings.Theme);
        ApplyCrosshairSettings(settings);
        CrosshairVisibility = settings.ShowCrosshair ? Visibility.Visible : Visibility.Collapsed;
        // The retained WPF fallback renders the standard cross only. The active
        // DirectComposition host renders the full crosshair catalog.
        SimpleCrosshairVisibility = settings.ShowCrosshair ? Visibility.Visible : Visibility.Collapsed;
        TechCrosshairVisibility = Visibility.Collapsed;
        SquadsVisibility = settings.ShowSquads ? Visibility.Visible : Visibility.Collapsed;
        MembersVisibility = settings.ShowMembers ? Visibility.Visible : Visibility.Collapsed;
        var hideMemberStatus = settings.EffectiveHideMemberOnlineStatus;
        MemberStatusVisibility = hideMemberStatus ? Visibility.Collapsed : Visibility.Visible;
        MemberLocationColumn = 2;
        MemberLocationColumnSpan = 1;
        var memberNameRatio = OverlayDisplaySettings.NormalizeMemberNameColumnRatio(settings.MemberNameColumnRatio);
        MemberNameColumnWidth = new GridLength(memberNameRatio, GridUnitType.Star);
        MemberStatusColumnWidth = hideMemberStatus ? new GridLength(0) : new GridLength(OverlayDisplaySettings.MemberStatusColumnPixelWidth);
        MemberLocationColumnWidth = new GridLength(1 - memberNameRatio, GridUnitType.Star);

        RefreshSquads(
            modules?.Overview.Scene.Players.ToArray() ?? playerArray,
            settings,
            zh,
            modules?.Overview.Scene.HasContent ?? hasFleet,
            localPresence,
            localShard,
            modules?.Overview.Scene.Context ?? sceneContext);
        RefreshGameEventNotifications(modules?.Events.Scene.Players.ToArray() ?? playerArray, settings, language,
            modules?.Events.Scene.HasContent ?? hasFleet, localShard, modules?.Events.Scene.Context ?? sceneContext);
        RefreshChatMessages(modules?.Chat.Chat ?? chatMessages ?? [], settings, zh, modules?.Chat.Scene.Context ?? sceneContext,
            modules?.Chat.ChatSourceKeys, modules?.Chat.ChatRowSources);

        var memberContext = sceneContext;
        var overviewContext = modules?.Overview.Scene.Context ?? sceneContext;
        sceneContext = modules?.Notice.Scene.Context ?? sceneContext;
        commandState = modules?.Notice.Command ?? commandState;
        hasFleet = modules?.Notice.Scene.HasContent ?? hasFleet;

        var nextNoticeTitle = string.IsNullOrWhiteSpace(commandState.NoticeTitle)
            ? sceneContext.Kind == OverlaySceneKind.Community ? "" : zh ? "舰队接入" : "FLEET LINK"
            : commandState.NoticeTitle!;
        var nextNoticeText = string.IsNullOrWhiteSpace(commandState.NoticeText)
            ? sceneContext.Kind == OverlaySceneKind.Community ? "" : hasFleet
                ? zh ? "已接入舰队频道，等待指挥同步" : "Fleet channel linked. Awaiting command sync."
                : zh ? "无组织。请先加入或创建组织。" : "No organization. Join or create an organization first."
            : commandState.NoticeText!;

        var nextNoticeSignature = $"{nextNoticeTitle}\n{nextNoticeText}";
        var communityNotice = sceneContext.Kind == OverlaySceneKind.Community;
        var validCommunityNotice = communityNotice && !sceneContext.IsFallback &&
            !string.IsNullOrWhiteSpace(sceneContext.ChatChannelId);
        if (validCommunityNotice && _communityNoticeChannel != sceneContext.ChatChannelId)
        {
            _communityNoticeChannel = sceneContext.ChatChannelId;
            _communityNoticeReceipt = null;
        }
        var shownKey = validCommunityNotice && modules is not null ? AnnouncementKey(modules.ScopeKey, sceneContext.ChatChannelId!) : null;
        if (_showNotice && modules?.Notice.Available != false && !nextNoticeSignature.Equals(_lastCommandNoticeSignature, StringComparison.Ordinal))
        {
            var hasNoticeBaseline = _lastCommandNoticeSignature.Length > 0;
            if (sceneContext.Kind == OverlaySceneKind.Community && _lastCommandNoticeSignature.Length > 0)
            {
                _pendingCommunicationEvents.Clear();
                if (_liveCommunicationEvent is null)
                { FleetNoticeTitle = ""; FleetNotice = ""; _noticeSecondsRemaining = 0; }
            }
            _lastCommandNoticeSignature = nextNoticeSignature;
            // 0.7.3 (user): an ordinary announcement is a reminder card only; the overlay top keeps
            // rallies and live reminders. Urgent announcements will return here once the service
            // marks them; nothing is guessed to be urgent.
            if (OverlayShowsAnnouncements && !string.IsNullOrWhiteSpace(nextNoticeText) && (!communityNotice || validCommunityNotice))
            {
                var receipt = communityNotice ? Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
                    System.Text.Encoding.UTF8.GetBytes(nextNoticeSignature))) : null;
                if (!communityNotice || receipt != _communityNoticeReceipt && !AnnouncementShown(shownKey, receipt!))
                {
                    QueueCommunicationEvent(nextNoticeTitle, nextNoticeText, hasNoticeBaseline, shownKey, receipt);
                    if (communityNotice) _communityNoticeReceipt = receipt;
                }
            }
        }

        SquadsTitle = overviewContext.Kind == OverlaySceneKind.PartyRoom
            ? zh ? "房间概况" : "ROOM OVERVIEW"
            : overviewContext.Kind == OverlaySceneKind.Community
            ? zh ? "组织概况" : "ORGANIZATION OVERVIEW"
            : zh ? "舰队总览" : "FLEET OVERVIEW";
        // the visor shows this title: Traditional for zh-TW too (11-12 "三语都要对上")
        var tw = language.Contains("TW", StringComparison.OrdinalIgnoreCase) || language.Contains("Hant", StringComparison.OrdinalIgnoreCase);
        MembersLocalOnly = !memberContext.WaitingForAutomaticCandidate && (modules is null
            ? memberContext.IsLocalOnly
            : modules.Members.ResourceKey == new OverlayResolvedSource(OverlaySourceMode.Local, null, true).ResourceKey);
        MembersTitle = MembersSourceTitle(memberContext, zh, tw);
        HotkeyToggleLabel = zh ? "热键切换" : "HOTKEY TOGGLE";
        OnChanged(nameof(NotificationVisibility));
    }

    internal bool MembersLocalOnly { get; private set; }

    /// <summary>
    /// The members title names the source (11-13 user, B: "成员模块也该显示当前信息来源"): the organization's name, "房间："
    /// and the room's name, or plain "成员" without a source. A long name scrolls on the visor (OverlayVisorDraw.Team).
    /// </summary>
    internal static string MembersSourceTitle(OverlaySceneContext context, bool zh, bool traditional)
    {
        string T(string simplified, string trad, string english) => !zh ? english : traditional ? trad : simplified;
        if (context.Kind == OverlaySceneKind.PartyRoom)
            return string.IsNullOrWhiteSpace(context.RoomTitle)
                ? T("房间成员", "房間成員", "ROOM MEMBERS")
                : T("房间：", "房間：", "ROOM: ") + context.RoomTitle.Trim();
        if (context.Kind == OverlaySceneKind.Community && !string.IsNullOrWhiteSpace(context.DisplayName))
            return context.DisplayName.Trim();
        return T("成员", "成員", "MEMBERS");
    }

    private void RefreshMembersFromAuthorizedRoster()
    {
        Members.Clear();
        var zh = _rosterLanguage.Equals("zh", StringComparison.OrdinalIgnoreCase);
        var source = _rosterDisplaySettings.HideSelfMember
            ? new OverlayAuthorizedRoster(_authorizedRoster.Members.Where(player => !player.IsSelf))
            : _authorizedRoster;
        var viewport = new OverlayRosterViewport(
            _memberPanelHeight,
            _rosterLocalShard,
            null,
            _rosterRotationCursor.Page,
            _rosterOfficialFleet,
            _rosterViewerPreferenceKey,
            _rosterRequiresRuntimeIdentity);
        var projection = OverlayRosterPlanner.Project(source, _rosterSelectionSettings, viewport);
        var shouldRotate =
            _rosterSelectionSettings.OverflowMode == OverlayRosterOverflowMode.Rotate &&
            projection.HiddenOnlineCount + projection.HiddenOfflineCount > 0;
        // Setting Interval restarts a running DispatcherTimer; frequent roster
        // refreshes must not keep postponing the next page.
        var interval = TimeSpan.FromSeconds(_rosterSelectionSettings.RotationIntervalSeconds);
        if (!_memberPageHeld && _rosterRotationTimer.Interval != interval) _rosterRotationTimer.Interval = interval;
        if (shouldRotate)
        {
            _rosterRotationTimer.Start();
        }
        else
        {
            _rosterRotationTimer.Stop();
        }

        var visible = source.Resolve(projection);
        var now = DateTimeOffset.UtcNow;
        ObserveMemberPaging(source, projection, viewport, visible, shouldRotate, now);
        for (var index = 0; index < visible.Count; index++)
        {
            var player = visible[index];
            var online = PlayerPresence.IsOnline(player.SharedPresence);
            var key = OverlayMemberPagingTracker.KeyOf(player);
            Members.Add(new OverlayMemberRow(
                FormatMemberName(player, _rosterDisplaySettings.MemberNameMode),
                player.SelfInvisible ? zh ? "隐身" : "Invisible"
                    : player.RealtimeStateUnknown ? zh ? "未知" : "Unknown" : player.SharedPresenceText,
                player.SharedShipDisplayText,
                LocalizeMemberLocation(player, _rosterLanguage),
                online && !player.SelfInvisible ? StatusPalette.SuccessBrush : StatusPalette.DisabledBrush,
                player.SharedLocationToolTip)
            {
                Key = key,
                Presence = player.SelfInvisible ? PlayerPresenceKind.Offline : player.RealtimeStateUnknown ? null : player.SharedPresence,
                Group = index < projection.Groups.Count ? projection.Groups[index] : null,
                CueStartedAtUtc = _memberPaging.CueStartedAt(key, now),
                IsSelf = player.IsSelf,
                SelfInvisible = player.SelfInvisible,
            });
        }

        if (projection.ShowOverflowSummary)
        {
            var hiddenTotal = projection.HiddenOnlineCount + projection.HiddenOfflineCount;
            var summary = source.Members.Any(player => player.RealtimeStateUnknown)
                ? zh ? $"另有 {hiddenTotal} 人" : $"{hiddenTotal} more members"
                : projection.HiddenOfflineCount > 0
                ? zh
                    ? $"另有 {hiddenTotal} 人（{projection.HiddenOnlineCount} 在线 / {projection.HiddenOfflineCount} 离线）"
                    : $"{hiddenTotal} more ({projection.HiddenOnlineCount} online / {projection.HiddenOfflineCount} offline)"
                : zh
                    ? $"另有 {projection.HiddenOnlineCount} 人在线"
                    : $"{projection.HiddenOnlineCount} more online";
            Members.Add(new OverlayMemberRow(summary, "", "", "", MutedBrush, ""));
        }

        if (Members.Count == 0)
        {
            Members.Add(new OverlayMemberRow(
                zh ? "暂无可显示成员" : "No visible members",
                "",
                "",
                "",
                MutedBrush,
                ""));
        }

        // DirectComposition observes the view model rather than the collection.
        // Notify once after the closed-set projection is rebuilt so viewport changes
        // and rotation ticks both publish a new render frame.
        OnChanged(nameof(Members));
    }

    public void QueueCommunicationEvent(string title, string detail) => QueueCommunicationEvent(title, detail, true);

    private void QueueCommunicationEvent(string title, string detail, bool newActivity, string? shownKey = null, string? receipt = null)
    {
        if (!_showNotice || string.IsNullOrWhiteSpace(title))
        {
            return;
        }

        var pending = new PendingCommunicationEvent(title.Trim(), detail?.Trim() ?? "",
            newActivity ? OverlayAppearanceActivity.Create(DateTimeOffset.UtcNow) : default, shownKey, receipt);
        if ((_noticeSecondsRemaining > 0 &&
             FleetNoticeTitle.Equals(pending.Title, StringComparison.Ordinal) &&
             FleetNotice.Equals(pending.Detail, StringComparison.Ordinal)) ||
            _pendingCommunicationEvents.Any(item => item.Title == pending.Title && item.Detail == pending.Detail))
        {
            return;
        }

        if (_noticeSecondsRemaining > 0)
        {
            while (_pendingCommunicationEvents.Count >= 20)
            {
                _pendingCommunicationEvents.Dequeue();
            }

            _pendingCommunicationEvents.Enqueue(pending);
            return;
        }

        ShowCommunicationEvent(pending);
    }

    private Guid? _liveCommunicationEvent;

    /// <summary>A live reminder (room invite / join request) holds the notice slot right now.</summary>
    internal bool LiveReminderActive => _liveCommunicationEvent is not null;

    internal bool TryShowLiveCommunicationEvent(Guid id, string title, string detail, int minimumSeconds = 0)
    {
        // A time-sensitive reminder outranks queued communication events; it never waits behind them.
        if (!_showNotice || _liveCommunicationEvent is not null && _noticeSecondsRemaining > 0 || !YieldSlotToLiveReminder()) return false;
        ShowCommunicationEvent(new PendingCommunicationEvent(title, detail, OverlayAppearanceActivity.Create(DateTimeOffset.UtcNow)));
        _noticeSecondsRemaining = Math.Max(_noticeSecondsRemaining, minimumSeconds);
        OnChanged(nameof(NoticeTimerLabel));
        _liveCommunicationEvent = id;
        return true;
    }

    internal void ClearLiveCommunicationEvent(Guid id)
    {
        if (_liveCommunicationEvent != id) return;
        _liveCommunicationEvent = null;
        _noticeAppearanceActivity = default;
        _noticeSecondsRemaining = 0;
        FleetNoticeTitle = "";
        FleetNotice = "";
        OnChanged(nameof(NoticeTimerLabel));
        OnChanged(nameof(NotificationVisibility));
    }

    private void ShowCommunicationEvent(PendingCommunicationEvent communicationEvent)
    {
        // Retain original admission time when an older queued notice becomes visible.
        _noticeAppearanceActivity = communicationEvent.AppearanceActivity;
        _liveCommunicationEvent = null;
        FleetNoticeTitle = communicationEvent.Title;
        FleetNotice = communicationEvent.Detail;
        _noticeSecondsRemaining = _communicationEventDurationSeconds;
        _announcementAwaitingScreen = communicationEvent.ShownKey is { } key
            ? (key, communicationEvent.Receipt!, communicationEvent.Title, communicationEvent.Detail) : null;
        _timer.Start();
        OnChanged(nameof(NoticeTimerLabel));
        OnChanged(nameof(NotificationVisibility));
    }

    private bool PromotePendingCommunicationEvent()
    {
        if (_pendingCommunicationEvents.Count == 0)
        {
            OnChanged(nameof(NotificationVisibility));
            return false;
        }

        // Another overlay may have put the same announcement on screen while this one waited.
        while (_pendingCommunicationEvents.TryDequeue(out var next))
        {
            if (next.ShownKey is { } key && AnnouncementShown(key, next.Receipt!)) continue;
            ShowCommunicationEvent(next);
            return true;
        }
        OnChanged(nameof(NotificationVisibility));
        return false;
    }

    private void RefreshChatMessages(
        IEnumerable<OverlayChatMessage> messages,
        OverlayDisplaySettings settings,
        bool zh,
        OverlaySceneContext sceneContext,
        IReadOnlyList<string>? authorizedSources = null,
        IReadOnlyDictionary<string, OverlayChatRowSource>? rowSources = null)
    {
        var channelId = sceneContext.ChatChannelId ??
                        (sceneContext.Kind == OverlaySceneKind.PartyRoom ? sceneContext.RoomId : "") ??
                        "";
        var enabled = settings.ShowChat && !string.IsNullOrWhiteSpace(channelId);
        var nextSignature = string.Join(
            '|',
            OverlayDisplaySettings.NormalizeChatDisplayMode(settings.ChatDisplayMode),
            settings.ChatSide,
            settings.ChatMaxVisibleCount,
            settings.ChatDurationSeconds.ToString("0.##", CultureInfo.InvariantCulture),
            settings.ChatShowSender,
            settings.ChatShowTimestamp,
            settings.ChatShowSystemMessages,
            settings.ChatHideSelfMessages,
            settings.ChatBarrageFontSize.ToString("0.##", CultureInfo.InvariantCulture),
            settings.ChatBarrageRegion,
            settings.ChatBarrageDensity,
            settings.ChatBarrageAvoidCenter,
            settings.ChatTextEdgeStrength);
        var resetBaseline = !_chatInitialized ||
                            !_chatChannelId.Equals(channelId, StringComparison.OrdinalIgnoreCase) ||
                            !_chatSettingsSignature.Equals(nextSignature, StringComparison.Ordinal);

        _chatDisplayMode = OverlayDisplaySettings.NormalizeChatDisplayMode(settings.ChatDisplayMode);
        _chatSide = settings.ChatSide;
        _chatMaxVisibleCount = OverlayDisplaySettings.ResolveChatBarrageCapacity(settings.ChatBarrageDensity);
        _chatDurationSeconds = OverlayDisplaySettings.NormalizeChatDuration(settings.ChatDurationSeconds);
        _chatSettings = settings;
        _chatZh = zh;
        // the visor names it chat in the overlay's language (11-12: "公告/通讯事件也该统一说法为当前实际")
        var traditional = _rosterLanguage.Contains("TW", StringComparison.OrdinalIgnoreCase) ||
                          _rosterLanguage.Contains("Hant", StringComparison.OrdinalIgnoreCase);
        // 11-13 user (请你定 1): always "organization chat" or "room chat", never the organization's own
        // name; only chat picked from organizations and rooms together keeps the plain "chat"
        ChatTitle = sceneContext.Kind == OverlaySceneKind.PartyRoom
            ? zh ? traditional ? "房間聊天" : "房间聊天" : "ROOM CHAT"
            : sceneContext.ChatChannelId == MultiChatChannel && !string.IsNullOrWhiteSpace(sceneContext.ChatChannelTitle)
                ? sceneContext.ChatChannelTitle
                : sceneContext.IsMainFleetChat
                    ? zh ? traditional ? "主艦隊聊天" : "主舰队聊天" : "MAIN FLEET CHAT"
                    : zh ? traditional ? "組織聊天" : "组织聊天" : "ORGANIZATION CHAT";
        OnChanged(nameof(ChatDisplayMode));
        OnChanged(nameof(ChatSide));

        if (!enabled)
        {
            ResetChatState();
            return;
        }

        var allMessages = messages
            .Where(message => message.ChannelId.Equals(channelId, StringComparison.OrdinalIgnoreCase))
            .Where(message => authorizedSources is null || authorizedSources.Contains(message.SourceKey ?? message.ChannelId))
            .DistinctBy(message => (message.SourceKey ?? message.ChannelId, message.Sequence))
            .OrderBy(message => message.CreatedAt).ThenBy(message => message.SourceKey, StringComparer.Ordinal).ThenBy(message => message.Sequence)
            .ToArray();
        var sourceKeys = (authorizedSources ?? [channelId]).ToHashSet(StringComparer.Ordinal);
        var latest = sourceKeys.ToDictionary(key => key, key => allMessages.Where(m => (m.SourceKey ?? m.ChannelId) == key)
            .Select(m => m.Sequence).DefaultIfEmpty(0).Max(), StringComparer.Ordinal);
        // Revoke visible AND queued messages before another animation tick.
        foreach (var row in ChatMessages.Where(row => row.ChatSourceKey != DirectMessageRowKey && !sourceKeys.Contains(row.ChatSourceKey)).ToArray()) ChatMessages.Remove(row);
        _chatAppearanceActivities.RemoveAll(item => !sourceKeys.Contains(item.Source));
        var pending = _pendingChatMessages.Where(p => sourceKeys.Contains(p.Message.SourceKey ?? p.Message.ChannelId)).ToArray();
        _pendingChatMessages.Clear();
        // Only an actual Host refresh can supply or renew a known author.
        // Preserve reception time, text and queue order, including messages not
        // present in this bounded refresh window.
        var refreshed = allMessages.ToDictionary(message => (message.SourceKey ?? message.ChannelId, message.Sequence));
        foreach (var item in pending)
        {
            var message = item.Message;
            if (refreshed.TryGetValue((message.SourceKey ?? message.ChannelId, message.Sequence), out var update))
                message = message with { SenderCallsign = update.SenderCallsign, SenderGameId = update.SenderGameId,
                    SenderColor = update.SenderColor, AuthorValidUntil = update.AuthorValidUntil,
                    SourceLabel = update.SourceLabel, SourceColor = update.SourceColor };
            else if (rowSources is not null)
            {
                var source = rowSources.GetValueOrDefault(message.SourceKey ?? message.ChannelId);
                message = message with { SourceLabel = source.Label, SourceColor = source.Color };
            }
            _pendingChatMessages.Enqueue(item with { Message = message });
        }
        foreach (var row in ChatMessages)
        {
            if (row.ChatSequence is { } sequence && refreshed.TryGetValue((row.ChatSourceKey, sequence), out var update))
            {
                update = update.WithoutExpiredAuthor(DateTimeOffset.Now);
                row.ChatAuthorValidUntil = update.AuthorValidUntil;
                row.ChatAnonymousTitle = ChatSenderTitleFor(update with { SenderCallsign = "", SenderGameId = "" }, settings, zh);
                row.RefreshChatAuthor(ChatSenderTitleFor(update, settings, zh), ParseChatAccentBrush(update.SenderColor),
                    new(update.SourceLabel, update.SourceColor), settings.ChatShowSender);
            }
            else if (row.ChatSequence is not null && rowSources is not null)
                row.RefreshChatSource(rowSources.GetValueOrDefault(row.ChatSourceKey), settings.ChatShowSender);
        }
        ExpireChatAuthors(DateTimeOffset.Now);
        foreach (var key in _chatLastSequences.Keys.Where(key => !sourceKeys.Contains(key)).ToArray()) _chatLastSequences.Remove(key);
        var newlyAdmitted = sourceKeys.Where(key => !_chatLastSequences.ContainsKey(key)).ToHashSet(StringComparer.Ordinal);
        var visibleMessages = allMessages
            .Where(message => settings.ChatShowSystemMessages || !message.IsSystem)
            .Where(message => !settings.ChatHideSelfMessages || !message.IsSelf)
            .ToArray();

        if (resetBaseline)
        {
            _chatAppearanceActivities.Clear();
            ChatMessages.Clear();
            _pendingChatMessages.Clear();
            _chatChannelId = channelId;
            _chatSettingsSignature = nextSignature;
            _chatLastSequences.Clear();
            foreach (var (key, sequence) in latest) _chatLastSequences[key] = sequence;
            _chatInitialized = true;
            if (_chatDisplayMode == OverlayChatDisplayMode.MessageList)
            {
                PopulateChatHistory(visibleMessages, settings, zh);
            }

            OnChanged(nameof(ChatVisibility));
            RefreshEventNotificationTimer();
            return;
        }

        var newMessages = visibleMessages.Where(message => !newlyAdmitted.Contains(message.SourceKey ?? message.ChannelId) &&
            message.Sequence > _chatLastSequences.GetValueOrDefault(message.SourceKey ?? message.ChannelId)).ToArray();
        if (_chatDisplayMode == OverlayChatDisplayMode.MessageList)
        {
            foreach (var message in newMessages) RecordChatAppearanceActivity(message);
            foreach (var (key, sequence) in latest) _chatLastSequences[key] = Math.Max(_chatLastSequences.GetValueOrDefault(key), sequence);
            PopulateChatHistory(visibleMessages, settings, zh);
            RefreshEventNotificationTimer();
            return;
        }

        foreach (var message in newMessages)
        {
            QueueOrShowChatMessage(message, settings, zh);
        }

        foreach (var (key, sequence) in latest) _chatLastSequences[key] = Math.Max(_chatLastSequences.GetValueOrDefault(key), sequence);
        RefreshEventNotificationTimer();
    }

    private void PopulateChatHistory(
        IReadOnlyList<OverlayChatMessage> messages,
        OverlayDisplaySettings settings,
        bool zh)
    {
        var existing = ChatMessages.Where(row => row.ChatSequence is not null)
            .ToDictionary(row => (row.ChatSourceKey, row.ChatSequence!.Value));
        var rows = messages.TakeLast(ChatMessageListHistoryCapacity).Select(message =>
            existing.TryGetValue((message.SourceKey ?? message.ChannelId, message.Sequence), out var row)
                ? row : CreateChatRow(message, settings, zh, DateTimeOffset.MaxValue)).ToArray();
        if (!ChatMessages.SequenceEqual(rows))
        {
            ChatMessages.Clear();
            foreach (var row in rows) ChatMessages.Add(row);
            ChatPulse++;
        }
        OnChanged(nameof(ChatVisibility));
    }

    private readonly GlobalQuietRuntime? _quiet;

    private void QueueOrShowChatMessage(OverlayChatMessage message, OverlayDisplaySettings settings, bool zh)
    {
        var quietActivation = _quiet?.Refresh().Activation ?? 0;
        if (_quiet?.Admit(QuietKind.OverlayChat) is QuietAdmission.Hold or QuietAdmission.Drop) return;
        var now = DateTimeOffset.Now;
        PrunePendingChatMessages(now);
        if (ChatMessages.Count >= _chatMaxVisibleCount)
        {
            if (_pendingChatMessages.Count >= MaximumPendingChatMessages) _pendingChatMessages.Dequeue();
            _pendingChatMessages.Enqueue(new(message, now, quietActivation));
            return;
        }

        ShowChatMessage(message, settings, zh, now);
    }

    private void PrunePendingChatMessages(DateTimeOffset now)
    {
        while (_pendingChatMessages.TryPeek(out var pending) && now - pending.ReceivedAt > PendingChatLifetime)
            _pendingChatMessages.Dequeue();
    }

    private void ShowChatMessage(
        OverlayChatMessage message,
        OverlayDisplaySettings settings,
        bool zh,
        DateTimeOffset now)
    {
        if (_quiet?.Peek(QuietKind.OverlayChat) is QuietAdmission.Hold or QuietAdmission.Drop) return;
        RecordChatAppearanceActivity(message);
        var row = CreateChatRow(message, settings, zh, now.AddSeconds(_chatDurationSeconds), now);
        if (_chatDisplayMode == OverlayChatDisplayMode.FullScreenBarrage)
        {
            var lane = ResolveAvailableChatBarrageLane();
            if (_animationFrameRate == OverlayAnimationFrameRate.Off && !PreserveBarrageMotion)
            {
                row.SetBarrageLane(lane);
            }
            else
            {
                row.BeginBarrage(now, ResolveChatBarrageDuration(row, settings), lane);
            }
        }
        else if (_animationFrameRate != OverlayAnimationFrameRate.Off)
        {
            row.BeginEnter(now, ResolveChatSlideOffset());
        }

        ChatMessages.Add(row);
        ChatPulse++;
        OnChanged(nameof(ChatVisibility));
    }

    private void RecordChatAppearanceActivity(OverlayChatMessage message)
    {
        // A bounded recent observation window, not a reaction queue. Consumers admit
        // only current-time activity and consume hidden/static observations immediately.
        if (_chatAppearanceActivities.Count >= MaximumPendingChatMessages) _chatAppearanceActivities.RemoveAt(0);
        _chatAppearanceActivities.Add((message.SourceKey ?? message.ChannelId, OverlayAppearanceActivity.Create(message.CreatedAt)));
    }

    public void ApplyChatBarrageViewportWidth(double viewportWidth)
    {
        if (double.IsFinite(viewportWidth) && viewportWidth > 0)
        {
            _chatBarrageViewportWidth = viewportWidth;
        }
    }

    // Temporary presentation policy, only enabled by the appearance preview.
    // Decorative Off and the functional reading movement are separate concerns.
    internal bool PreserveBarrageMotion { get; set; }
    internal OverlayAnimationFrameRate PreviewBarrageFrameRate { get; set; } = OverlayAnimationFrameRate.Fps60;

    private double ResolveChatBarrageDuration(
        OverlayEventNotificationRow row,
        OverlayDisplaySettings settings)
    {
        var fontSize = OverlayDisplaySettings.NormalizeChatBarrageFontSize(settings.ChatBarrageFontSize);
        var contentWidth =
            OverlayDisplaySettings.EstimateChatBarrageTextWidth(row.Title, fontSize) +
            OverlayDisplaySettings.EstimateChatBarrageTextWidth(row.Detail, fontSize) +
            (string.IsNullOrWhiteSpace(row.Timestamp) ? 0 : 52 * fontSize / 16d) +
            72;
        var travelDistance = Math.Max(1, _chatBarrageViewportWidth) + contentWidth + 120;
        return Math.Clamp(
            travelDistance / OverlayDisplaySettings.ResolveChatBarragePixelsPerSecond(settings.ChatDurationSeconds),
            4,
            30);
    }

    private int ResolveAvailableChatBarrageLane()
    {
        var occupied = ChatMessages
            .Where(message => message.BarrageLane >= 0)
            .Select(message => message.BarrageLane)
            .ToHashSet();
        var start = Random.Shared.Next(ChatBarrageLaneCount);
        for (var offset = 0; offset < ChatBarrageLaneCount; offset++)
        {
            var lane = (start + offset) % ChatBarrageLaneCount;
            if (!occupied.Contains(lane))
            {
                return lane;
            }
        }

        return start;
    }

    private OverlayEventNotificationRow CreateChatRow(
        OverlayChatMessage message,
        OverlayDisplaySettings settings,
        bool zh,
        DateTimeOffset expiresAt,
        DateTimeOffset? now = null)
    {
        message = message.WithoutExpiredAuthor(now ?? DateTimeOffset.Now);
        var title = ChatSenderTitleFor(message, settings, zh);
        var accent = ParseChatAccentBrush(message.SenderColor);
        var timestamp = settings.ChatShowTimestamp
            ? CommunicationTimeFormatter.Format(message.CreatedAt)
            : "";
        var row = new OverlayEventNotificationRow(
            title, message.Text, timestamp, accent,
            expiresAt, OverlayEventNotificationTypes.None)
        {
            ChatSourceKey = message.SourceKey ?? message.ChannelId, ChatSequence = message.Sequence,
            ChatAuthorValidUntil = message.AuthorValidUntil,
            ChatAnonymousTitle = ChatSenderTitleFor(message with { SenderCallsign = "", SenderGameId = "" }, settings, zh)
        };
        row.RefreshChatAuthor(title, accent, new(message.SourceLabel, message.SourceColor), settings.ChatShowSender);
        return row;
    }

    private static string ChatSenderTitleFor(OverlayChatMessage message, OverlayDisplaySettings settings, bool zh)
    {
        if (!settings.ChatShowSender) return zh ? "聊天消息" : "CHAT MESSAGE";
        return message.IsSystem
            ? zh ? "系统" : "SYSTEM"
            : FormatChatSender(message);
    }

    /// <summary>11-22: a mixed chat names each row's source short (about four Chinese characters, eight Latin), so the
    /// message keeps the room.</summary>
    internal static string? ShortChatSource(string? label)
    {
        if (string.IsNullOrWhiteSpace(label)) return null;
        label = label.Trim();
        var units = 0;
        for (var i = 0; i < label.Length; i++)
        {
            units += label[i] > 0x2E7F ? 2 : 1;
            if (units > 8) return label[..(char.IsLowSurrogate(label[i]) ? i - 1 : i)].TrimEnd() + "…";
        }
        return label;
    }

    private static string FormatChatSender(OverlayChatMessage message)
    {
        if (string.IsNullOrWhiteSpace(message.SenderCallsign))
        {
            return !string.IsNullOrWhiteSpace(message.SenderGameId) ? message.SenderGameId : message.IsMainFleet ? "" : "未知成员";
        }

        return string.IsNullOrWhiteSpace(message.SenderGameId) ||
               message.SenderCallsign.Equals(message.SenderGameId, StringComparison.OrdinalIgnoreCase)
            ? message.SenderCallsign
            : $"{message.SenderCallsign} ({message.SenderGameId})";
    }

    private static Brush ParseChatAccentBrush(string value)
    {
        try
        {
            return new SolidColorBrush((Color)System.Windows.Media.ColorConverter.ConvertFromString(value)!);
        }
        catch
        {
            return new SolidColorBrush(Color.FromRgb(105, 204, 255));
        }
    }

    internal void ClearAuthorizedContent(bool preserveDeviceLocalEvents = false, bool preserveAnnouncementReceipt = false)
    {
        _lastModules = null;
        if (!preserveAnnouncementReceipt) { _communityNoticeChannel = null; _communityNoticeReceipt = null; }
        _rosterRotationTimer.Stop();
        ResetMemberPaging();
        _liveCommunicationEvent = null;
        _noticeAppearanceActivity = default;
        ResetChatState();
        if (preserveDeviceLocalEvents)
            RemoveEventNotifications(row => !row.IsDeviceLocal, pending => !pending.IsDeviceLocal);
        else ClearEventNotifications();
        _pendingCommunicationEvents.Clear();
        _noticeSecondsRemaining = 0;
        _lastCommandNoticeSignature = "";
        FleetNoticeTitle = "";
        FleetNotice = "";
        _timer.Stop();
        _gameEventSnapshotInitialized = false;
        _gameEventSnapshotSceneKind = null;
        _gameEventPlayerStates.Clear();
        _locationBeforeArrival.Clear();
        _memberChangeFlood.Reset();
        _gameEventFleetState = OverlayGameEventFleetState.Empty;
        _lastGameEventLocalShard = "";
        _authorizedRoster = new([]);
        RoomSameServerCount = null;
        Members.Clear();
        Squads.Clear();
        CompactSquads.Clear();
        OnChanged(nameof(NotificationVisibility));
    }

    internal static string LocalizeMemberLocation(PlayerRow player, string language)
    {
        if (player.RealtimeStateUnknown) return "—";
        if (player.IsLowConfidenceLocationHidden)
            return language is "zh-Hant" or "zh-TW" ? "低可信度位置" :
                language.StartsWith("zh", StringComparison.OrdinalIgnoreCase) ? "低可信度位置" : "Low-confidence location";
        var text = LocationArrivalPresentation.ResolveCurrentLocation(player.SharedPresence,
            player.SharedHasServerSession, player.SharedLocationText, player.ArrivalPendingConfirmation,
            player.ArrivalTargetCode, language);
        return PlayerSessionStatePresentation.IsSessionStateText(text) || player.ArrivalPendingConfirmation
            ? text : LocationNameLocalizer.DisplayName(text, language.StartsWith("zh", StringComparison.OrdinalIgnoreCase) ? "zh" : "en");
    }

    private void ResetChatState()
    {
        _chatAppearanceActivities.Clear();
        var changed = ChatMessages.Count > 0 || _pendingChatMessages.Count > 0 || _chatInitialized;
        ChatMessages.Clear();
        _pendingChatMessages.Clear();
        _chatChannelId = "";
        _chatSettingsSignature = "";
        _chatLastSequences.Clear();
        _chatInitialized = false;
        if (changed)
        {
            OnChanged(nameof(ChatVisibility));
        }

        RefreshEventNotificationTimer();
    }

    public void ApplyOverviewPanelLayout(
        OverlaySquadStatusDisplayMode _,
        double panelWidth,
        double panelHeight)
    {
        _overviewPanelWidth = double.IsFinite(panelWidth) ? Math.Max(0, panelWidth) : 0;
        _overviewPanelHeight = double.IsFinite(panelHeight) ? Math.Max(0, panelHeight) : 0;

        // Fleet and room scenes share one dimension-driven information skeleton.
        // The serialized legacy mode remains readable for compatibility but can no
        // longer make the room scene regress to a second overview layout.
        SquadStatusCompactVisibility = Visibility.Collapsed;
        SquadStatusDetailVisibility = Visibility.Collapsed;
        var layout = OverlayOverviewLocationLayout.Resolve(
            _overviewPanelWidth,
            _overviewPanelHeight,
            OverviewTopLocations);
        OverviewVisibleLocations = layout.VisibleItems;
        var hasLocations = layout.VisibleItems.Count > 0;
        OverviewLocationsHorizontalVisibility = hasLocations &&
                                                layout.Orientation == OverlayOverviewLocationOrientation.Horizontal
            ? Visibility.Visible
            : Visibility.Collapsed;
        OverviewLocationsVerticalVisibility = hasLocations &&
                                              layout.Orientation == OverlayOverviewLocationOrientation.Vertical
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    private void RefreshGameEventNotifications(
        IReadOnlyCollection<PlayerRow> players,
        OverlayDisplaySettings settings,
        string language,
        bool hasFleet,
        string localShard,
        OverlaySceneContext sceneContext)
    {
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        _eventNotificationDurationSeconds = Math.Clamp(settings.EventNotificationDurationSeconds, 1, 12);
        _eventNotificationMaxVisibleCount = OverlayDisplaySettings.NormalizeEventNotificationMaxVisibleCount(settings.EventNotificationMaxVisibleCount);
        _eventNotificationPinImportant = settings.EventNotificationPinImportant;
        _eventNotificationSide = settings.EventNotificationSide;
        _eventNotificationAnimationScale = OverlayDisplaySettings.ResolveEventNotificationAnimationScale(settings.EventNotificationAnimationSpeed);
        var eventAppearance = OverlaySkinCatalog.Get(settings.Skin);
        _memberChangeFloodEnabled = eventAppearance.RenderKind == OverlaySkinRenderKind.Visor;
        _eventEnterDurationMs = eventAppearance.EventEnterDurationMs;
        _eventExitDurationMs = eventAppearance.EventExitDurationMs;
        _eventNotificationDurations = settings.EventNotificationDurations;
        _animationFrameRate = settings.AnimationFrameRate;
        var enabledTypes = OverlayDisplaySettings.NormalizeEventNotificationTypes(settings.EventNotificationTypes);
        var filtersChanged = _showEventNotifications != settings.ShowEventNotifications || _enabledEventTypes != enabledTypes;
        _showEventNotifications = settings.ShowEventNotifications;
        _enabledEventTypes = enabledTypes;
        if (filtersChanged)
            RemoveEventNotifications(row => !CanQueueEventType(row.EventType), pending => !CanQueueEventType(pending.EventType));
        RefreshEventNotificationRetentionSettings();
        CompleteEventNotificationMotionWhenDisabled(DateTimeOffset.Now);
        PromotePendingEventNotifications(DateTimeOffset.Now);
        var nextPlayerStates = BuildGameEventPlayerStates(players, settings.MemberNameMode, localShard, sceneContext.SharedFieldsOnly);
        var memberTotal = players.Select(ResolvePlayerEventKey).Distinct(StringComparer.OrdinalIgnoreCase).Count();
        var nextFleetState = BuildGameEventFleetState(nextPlayerStates, previousDominantRegion: null, memberTotal);
        var sceneKind = sceneContext.Kind;
        var sceneChanged = _gameEventSnapshotSceneKind.HasValue &&
                           _gameEventSnapshotSceneKind.Value != sceneKind;
        _gameEventSnapshotSceneKind = sceneKind;

        if (OverlayOverviewProjection.AllRealtimeUnknown(players, sceneContext))
        {
            // Freshness expiry is not an offline/game-exit event. Rebaseline
            // on recovery rather than fabricating transitions from unknown.
            // One member the room does not know keeps its last known state instead
            // (BuildGameEventPlayerStates), so the others' events still run. The
            // states from before the read went stale are dropped here: a member
            // that comes back later starts fresh, never compared with them
            // (review CX-VISOR-UNKNOWN-073-R1).
            _gameEventPlayerStates.Clear();
            _gameEventSnapshotInitialized = false;
            return;
        }

        if (sceneChanged)
        {
            ReplaceGameEventSnapshot(nextPlayerStates, nextFleetState, localShard);
            _gameEventSnapshotInitialized = true;
            if (!settings.ShowEventNotifications)
            {
                ClearEventNotifications();
            }
            return;
        }

        if (!settings.ShowEventNotifications)
        {
            ReplaceGameEventSnapshot(nextPlayerStates, nextFleetState, localShard);
            _gameEventSnapshotInitialized = true;
            ClearEventNotifications();
            return;
        }

        if (!sceneContext.IsLocalOnly)
        {
            QueueEventReceiverConnectionIfNeeded(language);
        }

        if (!_gameEventSnapshotInitialized)
        {
            ReplaceGameEventSnapshot(nextPlayerStates, nextFleetState, localShard);
            _gameEventSnapshotInitialized = true;
            return;
        }

        var eventTypes = OverlayDisplaySettings.NormalizeEventNotificationTypes(settings.EventNotificationTypes);
        if (eventTypes == OverlayEventNotificationTypes.None ||
            !hasFleet && !sceneContext.IsLocalOnly)
        {
            ReplaceGameEventSnapshot(nextPlayerStates, nextFleetState, localShard);
            return;
        }

        // Only diff what is known: a refresh that briefly lacks server data
        // must not read as a leave followed by a rejoin.
        nextPlayerStates = CarryKnownServerState(nextPlayerStates, localShard);
        nextFleetState = BuildGameEventFleetState(nextPlayerStates, _gameEventFleetState.DominantServerRegion, memberTotal);

        if (sceneContext.IsLocalOnly)
        {
            foreach (var player in players.Where(player => player.IsSelf))
            {
                var key = ResolvePlayerEventKey(player);
                if (nextPlayerStates.TryGetValue(key, out var nextState) &&
                    _gameEventPlayerStates.TryGetValue(key, out var previousState))
                {
                    QueuePlayerGameEvents(previousState, nextState, eventTypes, zh);
                }
            }

            ReplaceGameEventSnapshot(nextPlayerStates, nextFleetState, localShard, diffed: true);
            return;
        }

        QueueLocalServerSummaryIfNeeded(players, localShard, eventTypes, zh, sceneContext.Kind);
        QueueFleetSummaryEvents(_gameEventFleetState, nextFleetState, HasRealPresenceTransition(nextPlayerStates),
            eventTypes, zh, sceneContext.Kind);
        foreach (var player in players)
        {
            var key = ResolvePlayerEventKey(player);
            if (!nextPlayerStates.TryGetValue(key, out var nextState) ||
                !_gameEventPlayerStates.TryGetValue(key, out var previousState))
            {
                continue;
            }

            QueuePlayerGameEvents(previousState, nextState, eventTypes, zh);
        }

        ReplaceGameEventSnapshot(nextPlayerStates, nextFleetState, localShard, diffed: true);
    }

    private Dictionary<string, OverlayGameEventPlayerState> BuildGameEventPlayerStates(
        IReadOnlyCollection<PlayerRow> players,
        OverlayMemberNameMode memberNameMode,
        string localShard,
        bool sharedFieldsOnly = false)
    {
        var hasLocalShard = !string.IsNullOrWhiteSpace(localShard);
        var states = new Dictionary<string, OverlayGameEventPlayerState>(StringComparer.OrdinalIgnoreCase);
        foreach (var player in players)
        {
            var key = ResolvePlayerEventKey(player);
            if (player.RealtimeStateUnknown)
            {
                // a member whose state is not known fires nothing: its last known state stands, and a member never known
                // is left out until it is (11-14, a room member the relay does not know)
                if (_gameEventPlayerStates.TryGetValue(key, out var known)) states[key] = known;
                continue;
            }
            var serverRegion = TryGetOverlayPlayerServerRegion(player, localShard, sharedFieldsOnly);
            states[key] = new OverlayGameEventPlayerState(
                key,
                FormatMemberName(player, memberNameMode),
                IsGamePresence(player),
                serverRegion,
                hasLocalShard && IsPlayerOnLocalServer(player, localShard),
                player.IsSelf,
                IsSyncPausedLiveStatus(player.LiveStatus),
                NormalizeGameEventShip(player),
                NormalizeGameEventLocation(player),
                // only a quantum arrival waiting for confirmation is unconfirmed; an older piece of evidence (the location
                // score decaying between log lines) is not, and fires nothing (11-13 user: "现在我的地点一直是待确认")
                player.ArrivalPendingConfirmation,
                player.SharedEventTypes)
            {
                // The shard is shown only where the server itself may be shown.
                ServerShard = serverRegion is null || player.IsSelf || !PublicShardId.IsValid(player.ServerShard) ? null : player.ServerShard!.Trim(),
                Pinned = OverlayRosterPreferenceIdentity.Resolve(player) is { } preferenceKey &&
                    (_rosterSelectionSettings.PinnedAccountIds ?? []).Contains(preferenceKey, StringComparer.OrdinalIgnoreCase),
            };
        }

        return states;
    }

    private static OverlayGameEventFleetState BuildGameEventFleetState(
        IReadOnlyDictionary<string, OverlayGameEventPlayerState> states,
        string? previousDominantRegion,
        int memberTotal)
    {
        var groups = states.Values
            .Where(state => state.Online && !string.IsNullOrWhiteSpace(state.ServerRegion))
            .GroupBy(state => state.ServerRegion!, StringComparer.OrdinalIgnoreCase)
            .Select(group => (Region: group.First().ServerRegion!, Count: group.Count()))
            .OrderByDescending(group => group.Count)
            .ThenBy(group => group.Region, StringComparer.CurrentCulture)
            .ToArray();
        string? dominant;
        if (groups.Length == 0)
        {
            // No region evidence is unknown, not a change of primary server.
            dominant = previousDominantRegion;
        }
        else
        {
            // A tie keeps the announced region; only a clear new lead moves it.
            var held = groups.FirstOrDefault(group =>
                string.Equals(group.Region, previousDominantRegion, StringComparison.OrdinalIgnoreCase));
            dominant = held.Region is not null && held.Count == groups[0].Count
                ? previousDominantRegion
                : groups[0].Region;
        }

        return new OverlayGameEventFleetState(
            states.Values.Count(state => state.Online),
            // every authorized member, also one whose state was never known (left out of the compared states)
            memberTotal,
            dominant);
    }

    private Dictionary<string, OverlayGameEventPlayerState> CarryKnownServerState(
        Dictionary<string, OverlayGameEventPlayerState> next,
        string localShard)
    {
        var localShardKnown = !string.IsNullOrWhiteSpace(localShard);
        foreach (var (key, state) in next.ToArray())
        {
            if (!_gameEventPlayerStates.TryGetValue(key, out var previous) || !previous.Online || !state.Online)
            {
                continue;
            }

            // While a member stays in game, a missing region or an unknown local
            // shard keeps the last known server facts. Leaving the game still
            // ends them through the presence transition.
            var regionMissing = string.IsNullOrWhiteSpace(state.ServerRegion) &&
                                !string.IsNullOrWhiteSpace(previous.ServerRegion);
            if (!regionMissing && localShardKnown)
            {
                continue;
            }

            next[key] = state with
            {
                ServerRegion = regionMissing ? previous.ServerRegion : state.ServerRegion,
                SameServer = previous.SameServer
            };
        }

        return next;
    }

    private void ReplaceGameEventSnapshot(
        Dictionary<string, OverlayGameEventPlayerState> playerStates,
        OverlayGameEventFleetState fleetState,
        string localShard,
        bool diffed = false)
    {
        // a jump's starting place counts only when it was seen in a compared refresh of the same members (review R3)
        if (!diffed) _locationBeforeArrival.Clear();
        else foreach (var gone in _locationBeforeArrival.Keys.Where(key => !playerStates.ContainsKey(key)).ToList())
            _locationBeforeArrival.Remove(gone);
        _gameEventPlayerStates.Clear();
        foreach (var (key, state) in playerStates)
        {
            _gameEventPlayerStates[key] = state;
        }

        _gameEventFleetState = fleetState;
        // An empty shard is a gap, not a server exit; keep the last known one.
        if (!string.IsNullOrWhiteSpace(localShard))
        {
            _lastGameEventLocalShard = localShard;
        }
    }

    private void QueueLocalServerSummaryIfNeeded(
        IReadOnlyCollection<PlayerRow> players,
        string localShard,
        OverlayEventNotificationTypes eventTypes,
        bool zh,
        OverlaySceneKind sceneKind)
    {
        // Once per server: entering one, or moving to another. Returning to the
        // same shard after a data gap is not a new arrival.
        if (!ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.SameServer) ||
            string.IsNullOrWhiteSpace(localShard) ||
            string.Equals(_lastGameEventLocalShard, localShard, StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        var peers = players.Where(player => !player.IsSelf && IsGamePresence(player)).ToArray();
        if (sceneKind == OverlaySceneKind.PartyRoom &&
            !InformationOverlayServerEvidence.CanReportPeerCount(true,
                FleetServerRelationship.IsRecognizedShard(localShard), peers.Length,
                peers.Count(player => FleetServerRelationship.IsRecognizedShard(player.ServerShard)))) return;
        // Outside rooms the summary counts only members who share server events;
        // a shard shown in the overview does not authorize a notification about it.
        var counted = sceneKind == OverlaySceneKind.PartyRoom
            ? peers
            : peers.Where(player => PlayerEventSharingSettings.FromWireValue(player.SharedEventTypes).HasFlag(PlayerSharedEventTypes.Server)).ToArray();
        if (sceneKind != OverlaySceneKind.PartyRoom && counted.Length == 0) return;
        var sameServerCount = counted.Count(player => IsPlayerOnLocalServer(player, localShard));
        QueueEventNotification(
            OverlayEventNotificationTypes.SameServer,
            zh ? "同服概况" : "Same server",
            zh
                ? $"当前有 {sameServerCount.ToString(CultureInfo.InvariantCulture)} 名{(sceneKind == OverlaySceneKind.PartyRoom ? "房间成员" : "组织成员")}与你在同服务器"
                : $"{sameServerCount.ToString(CultureInfo.InvariantCulture)} {(sceneKind == OverlaySceneKind.PartyRoom ? "room members" : "fleet members")} share your server",
            AlertBrush,
            important: true);
    }

    private void QueuePlayerGameEvents(
        OverlayGameEventPlayerState previous,
        OverlayGameEventPlayerState next,
        OverlayEventNotificationTypes eventTypes,
        bool zh)
    {
        void QueueMemberEvent(OverlayEventNotificationTypes type, string title, string detail, Brush accent, bool important = false) =>
            QueueEventNotification(type, title, detail, accent, important,
                nameLength: OverlayEventDetail.PrefixLength(detail, next.DisplayName));

        if (previous.SyncPaused != next.SyncPaused &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Presence) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.MemberPresence))
        {
            var notice = FormatMemberPresenceNotification(next.DisplayName, next.Online, next.SyncPaused, zh);
            QueueMemberEvent(
                OverlayEventNotificationTypes.MemberPresence,
                notice.Title,
                notice.Detail,
                next.SyncPaused ? MutedBrush : OnlineBrush);
            return;
        }

        if (previous.Online != next.Online &&
            !previous.SyncPaused &&
            !next.SyncPaused &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Presence) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.MemberPresence))
        {
            var notice = FormatMemberPresenceNotification(next.DisplayName, next.Online, next.SyncPaused, zh);
            QueueMemberEvent(
                OverlayEventNotificationTypes.MemberPresence,
                notice.Title,
                notice.Detail,
                next.Online ? OnlineBrush : MutedBrush);
        }

        if (next.SyncPaused)
        {
            return;
        }

        if (previous.Online &&
            next.Online &&
            string.IsNullOrWhiteSpace(previous.ServerRegion) &&
            !string.IsNullOrWhiteSpace(next.ServerRegion) &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Server) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.MemberServer))
        {
            QueueMemberEvent(
                OverlayEventNotificationTypes.MemberServer,
                zh ? "成员进入服务器" : "Member entered server",
                zh ? $"{next.DisplayName} 进入 {GameServerRegionPresentation.ResolveRegion(next.ServerRegion, zh)}" : $"{next.DisplayName} entered {GameServerRegionPresentation.ResolveRegion(next.ServerRegion, zh)}",
                TitleBrush);
        }

        if (previous.Online &&
            !string.IsNullOrWhiteSpace(previous.ServerRegion) &&
            (string.IsNullOrWhiteSpace(next.ServerRegion) || !next.Online) &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Server) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.MemberServer))
        {
            QueueMemberEvent(
                OverlayEventNotificationTypes.MemberServer,
                zh ? "成员离开服务器" : "Member left server",
                zh ? $"{next.DisplayName} 已离开服务器" : $"{next.DisplayName} left server",
                MutedBrush);
        }

        // One member moved from one shard to another, neither of them yours (joining or leaving your
        // shard has its own notice below).
        if (previous.Online &&
            next.Online &&
            !next.IsSelf &&
            previous.SameServer == next.SameServer &&
            !next.SameServer &&
            previous.ServerShard is not null &&
            next.ServerShard is not null &&
            !previous.ServerShard.Equals(next.ServerShard, StringComparison.OrdinalIgnoreCase) &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Server) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.MemberServer))
        {
            var label = OverlayShardPresentation.Label(next.ServerShard, zh) ?? GameServerRegionPresentation.ResolveRegion(next.ServerRegion, zh);
            var detail = zh ? $"{next.DisplayName} 换到 {label}" : $"{next.DisplayName} moved to {label}";
            if (!TryQueueMemberChange(next, OverlayEventNotificationTypes.MemberServer, OverlayMemberChangeKind.Server,
                    zh ? $"换服 {label}" : $"server {label}", detail, zh))
                QueueMemberEvent(
                    OverlayEventNotificationTypes.MemberServer,
                    zh ? "换服" : "Changed server",
                    detail,
                    TitleBrush);
        }

        if (!previous.SameServer &&
            next.SameServer &&
            next.Online &&
            !next.IsSelf &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Server) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.SameServer))
        {
            QueueMemberEvent(
                OverlayEventNotificationTypes.SameServer,
                zh ? "同服成员" : "Same server member",
                zh ? $"{next.DisplayName} 进入与你相同服务器" : $"{next.DisplayName} joined your server",
                AlertBrush,
                important: true);
        }
        else if (previous.SameServer &&
                 !next.SameServer &&
                 !next.IsSelf &&
                 AllowsSharedEvent(next, PlayerSharedEventTypes.Server) &&
                 ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.SameServer))
        {
            QueueMemberEvent(
                OverlayEventNotificationTypes.SameServer,
                zh ? "同服成员离开" : "Same server left",
                zh ? $"{next.DisplayName} 已离开你的服务器" : $"{next.DisplayName} left your server",
                MutedBrush);
        }

        if (previous.Online &&
            next.Online &&
            !string.IsNullOrWhiteSpace(previous.Ship) &&
            !string.IsNullOrWhiteSpace(next.Ship) &&
            !previous.Ship.Equals(next.Ship, StringComparison.OrdinalIgnoreCase) &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Ship) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.ShipChange))
        {
            var shipDetail = OverlayEventShipPresentation.FormatShipChange(next.DisplayName, next.Ship, zh);
            if (!TryQueueMemberChange(next, OverlayEventNotificationTypes.ShipChange, OverlayMemberChangeKind.Ship,
                    zh ? $"换船 {OverlayEventShipPresentation.ShipName(next.Ship, zh)}" : $"ship {OverlayEventShipPresentation.ShipName(next.Ship, zh)}", shipDetail, zh))
                QueueMemberEvent(
                    OverlayEventNotificationTypes.ShipChange,
                    zh ? "飞船变化" : "Ship changed",
                    shipDetail,
                    TitleBrush);
        }

        // the place a member was at before a quantum arrival started waiting for confirmation (11-13 user: "为什么我没有改变
        // 位置还是会弹地点更新和量子抵达事件")
        if (!previous.LocationUnconfirmed && next.LocationUnconfirmed)
            _locationBeforeArrival[next.Key] = (previous.Location, DateTimeOffset.Now);
        if (previous.LocationUnconfirmed && !next.LocationUnconfirmed &&
            _locationBeforeArrival.Remove(next.Key, out var jump) &&
            !string.IsNullOrWhiteSpace(jump.Before) && string.Equals(jump.Before, next.Location, StringComparison.OrdinalIgnoreCase))
        {
            // confirmed where they were before the jump: nothing changed, so no card and nothing kept in the events list;
            // only this jump's provisional "quantum arrival" card goes, never an earlier confirmed one (review R3)
            var mergeKey = $"location:{next.Key}";
            RemoveEventNotifications(
                row => mergeKey.Equals(row.MergeKey, StringComparison.OrdinalIgnoreCase) &&
                    row.MergePhase == OverlayLocationMergePhase.Provisional && row.MergeUpdatedAt >= jump.Since,
                pending => mergeKey.Equals(pending.MergeKey, StringComparison.OrdinalIgnoreCase) &&
                    pending.MergePhase == OverlayLocationMergePhase.Provisional && pending.CreatedAt >= jump.Since);
        }
        else if (previous.Online &&
            next.Online &&
            (!string.IsNullOrWhiteSpace(previous.Location) || previous.LocationUnconfirmed) &&
            (!string.IsNullOrWhiteSpace(next.Location) || next.LocationUnconfirmed) &&
            (!string.Equals(previous.Location, next.Location, StringComparison.OrdinalIgnoreCase) ||
             previous.LocationUnconfirmed != next.LocationUnconfirmed) &&
            AllowsSharedEvent(next, PlayerSharedEventTypes.Location) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.LocationChange))
        {
            var displayLocation = FormatGameEventLocation(next.Location, zh);
            if (next.LocationUnconfirmed)
            {
                QueueMergeableLocationEventNotification(
                    next,
                    OverlayLocationMergePhase.Provisional,
                    zh ? "量子抵达" : "Quantum arrival",
                    string.IsNullOrWhiteSpace(next.Location)
                        ? zh ? $"{next.DisplayName} 量子航行结束，地点待确认" : $"{next.DisplayName} finished quantum travel; location pending"
                        : zh ? $"{next.DisplayName} 可能抵达：{displayLocation} · 待确认"
                            : $"{next.DisplayName} may have arrived at {displayLocation} · pending",
                    MutedBrush);
            }
            else if (previous.LocationUnconfirmed)
            {
                QueueMergeableLocationEventNotification(
                    next,
                    OverlayLocationMergePhase.Confirmed,
                    zh ? "地点已确认" : "Location confirmed",
                    zh
                        ? $"{next.DisplayName} 已抵达：{displayLocation}"
                        : $"{next.DisplayName} arrived at {displayLocation}",
                    TitleBrush);
            }
            else
            {
                var placeDetail = zh ? $"{next.DisplayName} 位置：{displayLocation}" : $"{next.DisplayName} location: {displayLocation}";
                if (!TryQueueMemberChange(next, OverlayEventNotificationTypes.LocationChange, OverlayMemberChangeKind.Place,
                        zh ? $"到达 {displayLocation}" : $"at {displayLocation}", placeDetail, zh))
                    QueueMemberEvent(
                        OverlayEventNotificationTypes.LocationChange,
                        zh ? "地点变化" : "Location changed",
                        placeDetail,
                        TitleBrush);
            }
        }

    }

    private static (string Title, string Detail) FormatMemberPresenceNotification(
        string displayName,
        bool nextOnline,
        bool nextSyncPaused,
        bool zh)
    {
        return nextOnline
            ? zh
                ? ("成员上线", $"{displayName} 已上线")
                : ("Member online", $"{displayName} is online")
            : zh
                ? ("成员离线", $"{displayName} 已下线")
                : ("Member offline", $"{displayName} is offline");
    }

    // A member present in both snapshots really entered or left the game. Roster
    // rows that are missing from one refresh, and sync pauses, are not that.
    private bool HasRealPresenceTransition(IReadOnlyDictionary<string, OverlayGameEventPlayerState> next) =>
        next.Any(pair => _gameEventPlayerStates.TryGetValue(pair.Key, out var previous) &&
                         !previous.SyncPaused && !pair.Value.SyncPaused &&
                         previous.Online != pair.Value.Online);

    private void QueueFleetSummaryEvents(
        OverlayGameEventFleetState previous,
        OverlayGameEventFleetState next,
        bool presenceChanged,
        OverlayEventNotificationTypes eventTypes,
        bool zh,
        OverlaySceneKind sceneKind)
    {
        if (previous.MemberCount > 0 &&
            presenceChanged &&
            previous.OnlineCount != next.OnlineCount &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.OnlineSummary))
        {
            QueueEventNotification(
                OverlayEventNotificationTypes.OnlineSummary,
                sceneKind == OverlaySceneKind.PartyRoom ? zh ? "房间游戏中" : "Room in game" : zh ? "舰队在线" : "Fleet online",
                zh
                    ? $"{(sceneKind == OverlaySceneKind.PartyRoom ? "房间游戏中" : "舰队在线")} {next.OnlineCount.ToString(CultureInfo.InvariantCulture)} / {next.MemberCount.ToString(CultureInfo.InvariantCulture)}"
                    : $"{(sceneKind == OverlaySceneKind.PartyRoom ? "Room in game" : "Fleet online")} {next.OnlineCount.ToString(CultureInfo.InvariantCulture)} / {next.MemberCount.ToString(CultureInfo.InvariantCulture)}",
                next.OnlineCount >= previous.OnlineCount ? OnlineBrush : MutedBrush,
                important: true);
        }

        if (!string.IsNullOrWhiteSpace(next.DominantServerRegion) &&
            !string.Equals(previous.DominantServerRegion, next.DominantServerRegion, StringComparison.OrdinalIgnoreCase) &&
            ShouldNotifyEvent(eventTypes, OverlayEventNotificationTypes.PrimaryServer))
        {
            QueueEventNotification(
                OverlayEventNotificationTypes.PrimaryServer,
                sceneKind == OverlaySceneKind.PartyRoom ? zh ? "房间服务器区域" : "Room server region" : zh ? "主服务器" : "Primary server",
                zh ? $"{(sceneKind == OverlaySceneKind.PartyRoom ? "房间人数最多区域" : "当前主服务器")}：{GameServerRegionPresentation.ResolveRegion(next.DominantServerRegion, zh)}" : $"{(sceneKind == OverlaySceneKind.PartyRoom ? "Busiest room region" : "Primary server")}: {GameServerRegionPresentation.ResolveRegion(next.DominantServerRegion, zh)}",
                AlertBrush,
                important: true);
        }
    }

    private static string? NormalizeGameEventShip(PlayerRow player)
    {
        return NormalizeGameEventValue(player.RawShip) ??
               NormalizeGameEventValue(player.ShipInfo) ??
               NormalizeGameEventValue(player.Ship);
    }

    private static string? NormalizeGameEventLocation(PlayerRow player)
    {
        if (player.IsLowConfidenceLocationHidden) return null;
        if (player.ArrivalPendingConfirmation) return NormalizeGameEventValue(player.ArrivalTargetCode);
        return NormalizeGameEventValue(player.RawLocation) ??
               NormalizeGameEventValue(player.Location);
    }

    private static string FormatGameEventLocation(string? location, bool zh)
    {
        return LocationNameLocalizer.DisplayName(location, zh ? "zh" : "en");
    }

    private static string? NormalizeGameEventValue(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return null;
        }

        var text = value.Trim();
        const string shipPrefix = "飞船：";
        const string locationPrefix = "地点：";
        if (text.StartsWith(shipPrefix, StringComparison.OrdinalIgnoreCase))
        {
            text = text[shipPrefix.Length..].Trim();
        }
        else if (text.StartsWith(locationPrefix, StringComparison.OrdinalIgnoreCase))
        {
            text = text[locationPrefix.Length..].Trim();
        }

        return IsUnknownGameEventValue(text) ||
               PlayerSessionStatePresentation.IsSessionStateText(text)
            ? null
            : text;
    }

    private static bool IsUnknownGameEventValue(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return true;
        }

        var text = value.Trim();
        return text.Equals("Unknown", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("None", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("N/A", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("未知", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("无", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("未连接", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("等待确认", StringComparison.OrdinalIgnoreCase) ||
               text.Equals("仅游戏中显示", StringComparison.OrdinalIgnoreCase) ||
               text.Contains("未知", StringComparison.OrdinalIgnoreCase) ||
               OverlayPlaceholderText.Is(text);
    }

    private static bool ShouldNotifyEvent(
        OverlayEventNotificationTypes enabledTypes,
        OverlayEventNotificationTypes eventType)
    {
        return (enabledTypes & eventType) == eventType;
    }

    private static bool AllowsSharedEvent(
        OverlayGameEventPlayerState player,
        PlayerSharedEventTypes eventType) =>
        PlayerEventSharingSettings.FromWireValue(player.SharedEventTypes).HasFlag(eventType);

    private static string ResolvePlayerEventKey(PlayerRow player)
    {
        return string.IsNullOrWhiteSpace(player.Callsign)
            ? player.Name
            : player.Callsign!;
    }

    internal void QueueEventReceiverConnectionIfNeeded(string language)
    {
        if (_eventNotificationConnectionQueued)
        {
            return;
        }

        var traditional = language.StartsWith("zh-Hant", StringComparison.OrdinalIgnoreCase) ||
                          language.Equals("zh-TW", StringComparison.OrdinalIgnoreCase) ||
                          language.Equals("zh-HK", StringComparison.OrdinalIgnoreCase);
        var simplified = !traditional && language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        _eventNotificationConnectionQueued = true;
        QueueSystemEventNotification(
            traditional ? "事件接收系統" : simplified ? "事件接收系统" : "Event receiver",
            traditional ? "已連接事件接收系統" : simplified ? "已连接事件接收系统" : "Event receiver connected",
            TitleBrush);
    }

    private void QueueSystemEventNotification(
        string title,
        string detail,
        Brush accent)
    {
        QueueOrShowEventNotification(new PendingOverlayEventNotification(
            title,
            detail,
            DateTime.Now.ToString("HH:mm", CultureInfo.InvariantCulture),
            accent,
            OverlayEventNotificationTypes.None,
            Important: false,
            MergeKey: null,
            OverlayLocationMergePhase.None,
            DateTimeOffset.Now));
    }

    private void QueueEventNotification(
        OverlayEventNotificationTypes eventType,
        string title,
        string detail,
        Brush accent,
        bool important = false,
        Func<bool>? isCurrent = null,
        Func<IReadOnlyList<PlayerRow>, OverlayEventDetail>? currentDetail = null,
        bool isDeviceLocal = false,
        bool negative = false,
        int nameLength = 0, string? contractMarkup = null)
    {
        QueueOrShowEventNotification(new PendingOverlayEventNotification(
            title,
            detail,
            DateTime.Now.ToString("HH:mm", CultureInfo.InvariantCulture),
            accent,
            eventType,
            important,
            MergeKey: null,
            OverlayLocationMergePhase.None,
            DateTimeOffset.Now, isCurrent, currentDetail,
            isDeviceLocal, negative, NameLength: nameLength, ContractMarkup: contractMarkup));
    }

    private void QueueMergeableLocationEventNotification(
        OverlayGameEventPlayerState player,
        OverlayLocationMergePhase mergePhase,
        string title,
        string detail,
        Brush accent)
    {
        QueueOrShowEventNotification(new PendingOverlayEventNotification(
            title,
            detail,
            DateTime.Now.ToString("HH:mm", CultureInfo.InvariantCulture),
            accent,
            OverlayEventNotificationTypes.LocationChange,
            Important: false,
            MergeKey: $"location:{player.Key}",
            mergePhase,
            DateTimeOffset.Now, NameLength: OverlayEventDetail.PrefixLength(detail, player.DisplayName)));
    }

    public void QueueGameEventNotification(
        OverlayEventNotificationTypes eventType,
        string title,
        string detail,
        bool important,
        bool positive,
        Func<bool>? isCurrent = null,
        Func<IReadOnlyList<PlayerRow>, string>? currentDetail = null,
        bool isDeviceLocal = false,
        string? displayName = null, string? contractMarkup = null)
    {
        // Existing shared activity puts its callsign in the title, including on refresh.
        QueueGameEventNotification(eventType, title, new OverlayEventDetail(detail, displayName), important, positive, isCurrent,
            currentDetail is null ? null : players => new OverlayEventDetail(currentDetail(players), displayName), isDeviceLocal, contractMarkup);
    }

    /// <summary>
    /// Visor overlay only: one teammate change through flood control. Returns false when flood control
    /// is off, so the caller queues the ordinary notice.
    /// </summary>
    private bool TryQueueMemberChange(
        OverlayGameEventPlayerState next,
        OverlayEventNotificationTypes eventType,
        OverlayMemberChangeKind kind,
        string part,
        string detail,
        bool zh)
    {
        if (!_memberChangeFloodEnabled) return false;
        if (!CanQueueEventType(eventType)) return true;
        var now = DateTimeOffset.Now;
        var line = _memberChangeFlood.Add(now, next.Key, next.DisplayName, next.Pinned, next.SameServer, kind, part, detail, zh);
        if (line.Update && TryRewriteEventLine(line, eventType, now)) return true;
        QueueOrShowEventNotification(new PendingOverlayEventNotification(
            line.Title,
            line.Detail,
            now.LocalDateTime.ToString("HH:mm", CultureInfo.InvariantCulture),
            TitleBrush,
            eventType,
            Important: false,
            MergeKey: line.Key,
            OverlayLocationMergePhase.None,
            now, NameLength: line.NameLength));
        return true;
    }

    /// <summary>Rewrites a shown or waiting line in place; false when it is already gone.</summary>
    private bool TryRewriteEventLine(OverlayMemberChangeLine line, OverlayEventNotificationTypes eventType, DateTimeOffset now)
    {
        var timestamp = now.LocalDateTime.ToString("HH:mm", CultureInfo.InvariantCulture);
        var visible = EventNotifications.LastOrDefault(row => !row.IsExiting && line.Key.Equals(row.MergeKey, StringComparison.OrdinalIgnoreCase));
        if (visible is not null)
        {
            visible.MergeContent(line.Title, line.Detail, timestamp, TitleBrush, OverlayLocationMergePhase.None, now,
                now.AddSeconds(ResolveEventNotificationDuration(eventType)), line.NameLength);
            EventNotificationPulse++;
            OnChanged(nameof(EventNotificationVisibility));
            RefreshEventNotificationTimer();
            return true;
        }
        var pending = _pendingEventNotifications.ToArray();
        var index = Array.FindLastIndex(pending, row => line.Key.Equals(row.MergeKey, StringComparison.OrdinalIgnoreCase));
        if (index < 0) return false;
        pending[index] = pending[index] with
        {
            Title = line.Title, Detail = line.Detail, NameLength = line.NameLength, Timestamp = timestamp
        };
        _pendingEventNotifications.Clear();
        foreach (var row in pending) _pendingEventNotifications.Enqueue(row);
        return true;
    }

    private void QueueOrShowEventNotification(PendingOverlayEventNotification notification)
    {
        if (!CanQueueEventType(notification.EventType) || notification.IsCurrent?.Invoke() == false) return;
        if (!notification.IsDeviceLocal && notification.EventType != OverlayEventNotificationTypes.None &&
            (notification.EventType & ~CardOnlyEventTypes) == 0) return;
        PrunePendingEventNotifications(DateTimeOffset.Now);
        if (TryMergeEventNotification(notification))
        {
            return;
        }

        if (EventNotifications.Count >= _eventNotificationMaxVisibleCount)
        {
            if (_pendingEventNotifications.Count >= MaximumPendingEventNotifications)
            {
                var pending = _pendingEventNotifications.ToList();
                var removeAt = pending.FindIndex(row => !row.Important);
                pending.RemoveAt(removeAt < 0 ? 0 : removeAt);
                _pendingEventNotifications.Clear();
                foreach (var retained in pending) _pendingEventNotifications.Enqueue(retained);
            }
            _pendingEventNotifications.Enqueue(notification);
            OnChanged(nameof(PendingEventNotificationCount));
            RefreshEventNotificationTimer();
            return;
        }

        ShowEventNotification(notification, DateTimeOffset.Now);
    }

    private void ShowEventNotification(PendingOverlayEventNotification notification, DateTimeOffset now)
    {
        if (!IsPendingEventCurrent(notification, now)) return;
        var durationSeconds = ResolveEventNotificationDuration(notification.EventType);
        var expiresAt = notification.Important && _eventNotificationPinImportant
            ? DateTimeOffset.MaxValue
            : now.AddSeconds(durationSeconds);
        var current = notification.CurrentDetail?.Invoke(_authorizedRoster.EventMembers);
        var row = new OverlayEventNotificationRow(
            notification.Title,
            current?.Text ?? notification.Detail,
            notification.Timestamp,
            notification.Accent,
            expiresAt,
            notification.EventType)
        {
            NameLength = current?.NameLength ?? notification.NameLength,
            ContractMarkup = notification.ContractMarkup
        };
        row.ConfigureMerge(notification.MergeKey, notification.MergePhase, notification.CreatedAt);
        row.CurrentDetail = notification.CurrentDetail;
        row.IsDeviceLocal = notification.IsDeviceLocal;
        row.Negative = notification.Negative;
        if (notification.IsCurrent is not null) _eventValidity.Add(row, notification.IsCurrent);
        if (_animationFrameRate != OverlayAnimationFrameRate.Off)
        {
            row.BeginEnter(now, ResolveEventNotificationSlideOffset());
        }

        EventNotifications.Add(row);
        EventNotificationPulse++;
        OnChanged(nameof(EventNotificationVisibility));
        RefreshEventNotificationTimer();
    }

    // continuous play never enters either event box, not even as a device-local line (11-14)
    private bool CanQueueEventType(OverlayEventNotificationTypes type) => type != OverlayEventNotificationTypes.LocalPlayReminder && _showEventNotifications &&
        (type == OverlayEventNotificationTypes.None || _enabledEventTypes.HasFlag(type));

    /// <summary>
    /// 0.7.3, user: "上线这种事完全没有必要在浮层的事件里出现了，他只在windows提醒卡片出现就可以了".
    /// Teammates' online/offline and the online-count summary are reminder cards only, in every overlay
    /// appearance; the saved event switches are kept so the cards can inherit an explicit off. The
    /// player's own device-local events (own game start/stop) still show.
    /// </summary>
    // Tests of the announcement-once machinery (kept for urgent announcements later) turn it on.
    internal static bool OverlayShowsAnnouncements { get; set; }

    internal const OverlayEventNotificationTypes CardOnlyEventTypes =
        OverlayEventNotificationTypes.MemberPresence | OverlayEventNotificationTypes.OnlineSummary |
        // 11-14: continuous play is a small card only (user: "不要，只走小卡片")
        OverlayEventNotificationTypes.LocalPlayReminder;

    private bool TryMergeEventNotification(PendingOverlayEventNotification notification)
    {
        if (notification.MergePhase != OverlayLocationMergePhase.Confirmed ||
            string.IsNullOrWhiteSpace(notification.MergeKey))
        {
            return false;
        }

        var now = DateTimeOffset.Now;
        var visible = EventNotifications.LastOrDefault(row =>
            !row.IsExiting &&
            row.MergePhase == OverlayLocationMergePhase.Provisional &&
            notification.MergeKey.Equals(row.MergeKey, StringComparison.OrdinalIgnoreCase) &&
            now - row.MergeUpdatedAt <= LocationEventMergeWindow);
        if (visible is not null)
        {
            visible.MergeContent(
                notification.Title,
                notification.Detail,
                notification.Timestamp,
                notification.Accent,
                notification.MergePhase,
                now,
                now.AddSeconds(ResolveEventNotificationDuration(notification.EventType)), notification.NameLength);
            EventNotificationPulse++;
            OnChanged(nameof(EventNotificationVisibility));
            RefreshEventNotificationTimer();
            return true;
        }

        var pending = _pendingEventNotifications.ToArray();
        var pendingIndex = Array.FindLastIndex(pending, row =>
            row.MergePhase == OverlayLocationMergePhase.Provisional &&
            notification.MergeKey.Equals(row.MergeKey, StringComparison.OrdinalIgnoreCase) &&
            now - row.CreatedAt <= LocationEventMergeWindow);
        if (pendingIndex < 0)
        {
            return false;
        }

        pending[pendingIndex] = notification with { CreatedAt = now };
        _pendingEventNotifications.Clear();
        foreach (var row in pending)
        {
            _pendingEventNotifications.Enqueue(row);
        }

        return true;
    }

    private double ResolveEventNotificationDuration(OverlayEventNotificationTypes eventType)
    {
        return eventType == OverlayEventNotificationTypes.None
            ? _eventNotificationDurationSeconds
            : _eventNotificationDurations.Resolve(eventType, _eventNotificationDurationSeconds);
    }

    private bool PromotePendingEventNotifications(DateTimeOffset now)
    {
        var promoted = false;
        while (EventNotifications.Count < _eventNotificationMaxVisibleCount &&
               _pendingEventNotifications.TryDequeue(out var pending))
        {
            ShowEventNotification(pending, now);
            promoted = true;
        }

        if (promoted)
        {
            OnChanged(nameof(PendingEventNotificationCount));
        }

        return promoted;
    }

    private bool IsPendingEventCurrent(PendingOverlayEventNotification notification, DateTimeOffset now) =>
        now - notification.CreatedAt <= PendingEventLifetime && CanQueueEventType(notification.EventType) &&
        notification.IsCurrent?.Invoke() != false;

    private bool PrunePendingEventNotifications(DateTimeOffset now)
    {
        if (_pendingEventNotifications.Count == 0) return false;
        var retained = _pendingEventNotifications.Where(row => IsPendingEventCurrent(row, now)).ToArray();
        if (retained.Length == _pendingEventNotifications.Count) return false;
        _pendingEventNotifications.Clear();
        foreach (var pending in retained) _pendingEventNotifications.Enqueue(pending);
        OnChanged(nameof(PendingEventNotificationCount));
        return true;
    }

    private void RefreshEventNotificationRetentionSettings()
    {
        var changed = false;
        var now = DateTimeOffset.Now;
        if (!_eventNotificationPinImportant)
        {
            var fallbackExpiresAt = now.AddSeconds(_eventNotificationDurationSeconds);
            foreach (var notification in EventNotifications)
            {
                if (notification.ExpiresAt == DateTimeOffset.MaxValue)
                {
                    notification.ExpiresAt = fallbackExpiresAt;
                    changed = true;
                }
            }
        }

        if (changed)
        {
            OnChanged(nameof(EventNotificationVisibility));
        }

        RefreshEventNotificationTimer();
    }

    private sealed record OverlayGameEventPlayerState(
        string Key,
        string DisplayName,
        bool Online,
        string? ServerRegion,
        bool SameServer,
        bool IsSelf,
        bool SyncPaused,
        string? Ship,
        string? Location,
        bool LocationUnconfirmed,
        int SharedEventTypes)
    {
        public string? ServerShard { get; init; }

        public bool Pinned { get; init; }
    }

    private sealed record OverlayGameEventFleetState(
        int OnlineCount,
        int MemberCount,
        string? DominantServerRegion)
    {
        public static OverlayGameEventFleetState Empty { get; } = new(0, 0, null);
    }

    private void TickEventNotifications(DateTimeOffset now)
    {
        // Capture before advancing: the last entering row may become settled
        // this tick, but its exact final opacity/offset still needs publication.
        var hadAnimatingNotification = EventNotifications.Any(notification => notification.IsAnimating);
        var changed = PrunePendingEventNotifications(now);
        var slideOffset = ResolveEventNotificationSlideOffset();
        foreach (var notification in EventNotifications)
        {
            if (!notification.IsExiting && (notification.ExpiresAt <= now ||
                _eventValidity.TryGetValue(notification, out var isCurrent) && !isCurrent()))
            {
                if (_animationFrameRate == OverlayAnimationFrameRate.Off)
                {
                    notification.MarkForImmediateRemoval();
                }
                else
                {
                    notification.BeginExit(now, slideOffset);
                }
                changed = true;
            }
        }

        var removed = false;
        for (var index = EventNotifications.Count - 1; index >= 0; index--)
        {
            if (EventNotifications[index].AdvanceAnimation(now, _eventNotificationAnimationScale,
                    _eventEnterDurationMs, _eventExitDurationMs))
            {
                EventNotifications.RemoveAt(index);
                removed = true;
            }
        }

        var promoted = removed && PromotePendingEventNotifications(now);

        if (changed || removed || promoted || hadAnimatingNotification || EventNotifications.Any(notification => notification.IsAnimating))
        {
            EventNotificationAnimationFrame++;
        }

        if (changed || removed || promoted)
        {
            OnChanged(nameof(EventNotificationVisibility));
        }

        RefreshEventNotificationTimer();
    }

    private void TickChatMessages(DateTimeOffset now)
    {
        ExpireChatAuthors(now);
        if (_chatDisplayMode != OverlayChatDisplayMode.FullScreenBarrage)
        {
            RefreshEventNotificationTimer();
            return;
        }

        PrunePendingChatMessages(now);

        var removed = false;
        for (var index = ChatMessages.Count - 1; index >= 0; index--)
        {
            var message = ChatMessages[index];
            var completed = _animationFrameRate == OverlayAnimationFrameRate.Off && !PreserveBarrageMotion
                ? message.ExpiresAt <= now
                : message.AdvanceBarrage(now);
            if (completed)
            {
                ChatMessages.RemoveAt(index);
                removed = true;
            }
        }

        var promoted = false;
        while (removed &&
               ChatMessages.Count < _chatMaxVisibleCount &&
               PendingOverlayChatMessage<OverlayChatMessage>.TryDequeue(_pendingChatMessages, _quiet, out var pending))
        {
            ShowChatMessage(pending.Message, _chatSettings, _chatZh, now);
            promoted = true;
        }

        if (removed || promoted)
        {
            ChatAnimationFrame++;
        }

        if (removed || promoted)
        {
            OnChanged(nameof(ChatVisibility));
        }

        RefreshEventNotificationTimer();
    }

    private void ExpireChatAuthors(DateTimeOffset now)
    {
        var changed = false;
        foreach (var row in ChatMessages)
        {
            if (row.ChatAuthorValidUntil is not { } until || now < until) continue;
            row.RefreshChatAuthor(row.ChatAnonymousTitle, ParseChatAccentBrush(""), row.ChatSource, _chatSettings.ChatShowSender);
            row.ChatAuthorValidUntil = null;
            changed = true;
        }
        if (changed) ChatAnimationFrame++;
    }

    private double ResolveChatSlideOffset()
    {
        return _chatSide == OverlayChatSide.Left
            ? -EventNotificationSlideDistance
            : EventNotificationSlideDistance;
    }

    private double ResolveEventNotificationSlideOffset()
    {
        return _eventNotificationSide == OverlayEventNotificationSide.Left
            ? -EventNotificationSlideDistance
            : EventNotificationSlideDistance;
    }

    private void RefreshEventNotificationTimer()
    {
        var hasAnimatingNotification = EventNotifications.Any(notification => notification.IsAnimating) ||
                                       ChatMessages.Any(message => message.IsEntering || message.IsExiting);
        if (hasAnimatingNotification)
        {
            _eventNotificationTimer.Interval = ResolveEventNotificationAnimationInterval();
            _eventNotificationTimer.Start();
            return;
        }

        if (_pendingEventNotifications.Count > 0 ||
            EventNotifications.Any(notification => !notification.IsExiting &&
                (notification.ExpiresAt < DateTimeOffset.MaxValue || _eventValidity.TryGetValue(notification, out _))) ||
            ChatMessages.Any(message => !message.IsExiting &&
                (message.ExpiresAt < DateTimeOffset.MaxValue || message.ChatAuthorValidUntil is not null)))
        {
            _eventNotificationTimer.Interval = EventNotificationIdleInterval;
            _eventNotificationTimer.Start();
            return;
        }

        _eventNotificationTimer.Stop();
    }

    private void ClearEventNotifications()
    {
        if (EventNotifications.Count == 0 && _pendingEventNotifications.Count == 0)
        {
            return;
        }

        EventNotifications.Clear();
        _pendingEventNotifications.Clear();
        OnChanged(nameof(EventNotificationVisibility));
        OnChanged(nameof(PendingEventNotificationCount));
        RefreshEventNotificationTimer();
    }

    private void RemoveEventNotifications(Func<OverlayEventNotificationRow, bool> removeVisible,
        Func<PendingOverlayEventNotification, bool> removePending)
    {
        for (var index = EventNotifications.Count - 1; index >= 0; index--)
            if (removeVisible(EventNotifications[index])) EventNotifications.RemoveAt(index);
        var retained = _pendingEventNotifications.Where(row => !removePending(row)).ToArray();
        _pendingEventNotifications.Clear();
        foreach (var pending in retained) _pendingEventNotifications.Enqueue(pending);
        OnChanged(nameof(EventNotificationVisibility));
        OnChanged(nameof(PendingEventNotificationCount));
        RefreshEventNotificationTimer();
    }

    private TimeSpan ResolveEventNotificationAnimationInterval()
    {
        var fps = (int)_animationFrameRate;
        return fps > 0
            ? TimeSpan.FromMilliseconds(1000.0 / fps)
            : EventNotificationIdleInterval;
    }

    private void CompleteEventNotificationMotionWhenDisabled(DateTimeOffset now)
    {
        if (_animationFrameRate != OverlayAnimationFrameRate.Off)
        {
            return;
        }

        var removed = false;
        for (var index = EventNotifications.Count - 1; index >= 0; index--)
        {
            if (EventNotifications[index].CompleteMotionImmediately())
            {
                EventNotifications.RemoveAt(index);
                removed = true;
            }
        }

        if (removed)
        {
            PromotePendingEventNotifications(now);
            OnChanged(nameof(EventNotificationVisibility));
        }
    }

    // NameLength counts UTF-16 code units of the complete member name at the start of Detail, or zero if absent.
    private sealed record PendingOverlayEventNotification(
        string Title,
        string Detail,
        string Timestamp,
        Brush Accent,
        OverlayEventNotificationTypes EventType,
        bool Important,
        string? MergeKey,
        OverlayLocationMergePhase MergePhase,
        DateTimeOffset CreatedAt,
        Func<bool>? IsCurrent = null,
        Func<IReadOnlyList<PlayerRow>, OverlayEventDetail>? CurrentDetail = null,
        bool IsDeviceLocal = false,
        bool Negative = false,
        int NameLength = 0, string? ContractMarkup = null);

    // ShownKey/Receipt mark an announcement; it counts as shown only once it reaches the slot.
    private sealed record PendingCommunicationEvent(string Title, string Detail, OverlayAppearanceActivity AppearanceActivity,
        string? ShownKey = null, string? Receipt = null);

    private static bool IsGamePresence(PlayerRow player) =>
        player.Presence == PlayerPresenceKind.InGame;

    private static bool IsSyncPausedLiveStatus(string? liveStatus)
    {
        if (string.IsNullOrWhiteSpace(liveStatus))
        {
            return false;
        }

        var normalized = liveStatus.Trim()
            .Replace(" ", "", StringComparison.Ordinal)
            .Replace("-", "", StringComparison.Ordinal)
            .Replace("_", "", StringComparison.Ordinal)
            .ToUpperInvariant();
        return normalized is "PAUSED" or "STOPPED" or "SUSPENDED" or "SYNCSTOPPED" or "SYNCPAUSED";
    }

    private void ApplyCrosshairSettings(OverlayDisplaySettings settings)
    {
        var size = OverlayDisplaySettings.NormalizeCrosshairSize(settings.CrosshairSize);
        var thickness = Math.Clamp(settings.CrosshairThickness, 1, 8);
        var gap = OverlayDisplaySettings.NormalizeCrosshairGap(settings.CrosshairGap);
        var centerMarkSize = OverlayDisplaySettings.NormalizeCrosshairCenterMarkSize(settings.CrosshairCenterMarkSize);
        var showCenterMark = settings.CrosshairShowCenterMark && centerMarkSize > 0.5;
        CrosshairSize = size;
        CrosshairOpacity = Math.Clamp(settings.CrosshairOpacity, 0.2, 1.0);
        CrosshairOutlineOpacity = OverlayDisplaySettings.NormalizeCrosshairOutlineOpacity(settings.CrosshairOutlineOpacity);
        CrosshairCenterMarkVisibility = showCenterMark ? Visibility.Visible : Visibility.Collapsed;

        var simpleCompensation = 96.0 / size;
        SimpleCrosshairStrokeThickness = thickness * simpleCompensation;
        SimpleCrosshairDotSize = Math.Max(1, centerMarkSize) * simpleCompensation;
        var simpleArm = Math.Clamp(38 - gap, 12, 30);
        SimpleCrosshairNegativeFar = 48 - gap - simpleArm;
        SimpleCrosshairNegativeNear = 48 - gap;
        SimpleCrosshairPositiveNear = 48 + gap;
        SimpleCrosshairPositiveFar = 48 + gap + simpleArm;

        var techCompensation = 142.0 / size;
        TechCrosshairStrokeThickness = thickness * techCompensation;
        TechCrosshairThinStrokeThickness = Math.Max(1, thickness * 0.72) * techCompensation;
        TechCrosshairCornerStrokeThickness = Math.Max(0.8, thickness * 0.6) * techCompensation;
        var techGap = gap * (23.0 / 14.0);
        var techArm = Math.Clamp(53 - techGap, 20, 38);
        TechCrosshairMainNegativeFar = 71 - techGap - techArm;
        TechCrosshairMainNegativeNear = 71 - techGap;
        TechCrosshairMainPositiveNear = 71 + techGap;
        TechCrosshairMainPositiveFar = 71 + techGap + techArm;
        TechCrosshairCenterMarkSize = Math.Max(4, centerMarkSize * 3.0);
        TechCrosshairCenterMarkData = BuildTechCrosshairCenterMarkData(centerMarkSize);

        if (!settings.CrosshairUseThemeColor &&
            TryParseHexColor(settings.CrosshairColor, out var customColor))
        {
            CrosshairBrush = BrushFromArgb(215, customColor.R, customColor.G, customColor.B);
        }
    }

    private static string BuildTechCrosshairCenterMarkData(double centerMarkSize)
    {
        var center = 71.0;
        var inner = Math.Max(4, centerMarkSize * 1.2);
        var outer = Math.Min(22, inner + 12);
        return string.Format(
            CultureInfo.InvariantCulture,
            "M{0:0.##},{1:0.##} L{2:0.##},{1:0.##} M{3:0.##},{1:0.##} L{4:0.##},{1:0.##} M{1:0.##},{0:0.##} L{1:0.##},{2:0.##} M{1:0.##},{3:0.##} L{1:0.##},{4:0.##}",
            center - outer,
            center,
            center - inner,
            center + inner,
            center + outer);
    }

    private void ApplyTheme(OverlayVisualTheme theme)
    {
        if (theme == OverlayVisualTheme.Verdict)
        {
            PanelBackgroundBrush = BrushFromArgb(224, 8, 10, 13);
            PanelBorderBrush = BrushFromRgb(200, 206, 212);
            TitleBrush = BrushFromRgb(247, 245, 240);
            TextBrush = BrushFromRgb(247, 245, 240);
            MutedBrush = BrushFromRgb(174, 181, 189);
            AlertBrush = BrushFromRgb(255, 25, 23);
            IconBackgroundBrush = BrushFromArgb(148, 24, 4, 9);
            OnlineBrush = BrushFromRgb(247, 245, 240);
            OfflineBrush = BrushFromArgb(107, 174, 181, 189);
            SetCrosshairBrushes(235, 247, 255, 255, 240, 0);
            return;
        }

        if (theme == OverlayVisualTheme.NightShadow)
        {
            PanelBackgroundBrush = BrushFromArgb(204, 7, 8, 10);
            PanelBorderBrush = BrushFromRgb(62, 66, 72);
            TitleBrush = BrushFromRgb(232, 237, 242);
            TextBrush = BrushFromRgb(232, 237, 242);
            MutedBrush = BrushFromRgb(135, 145, 156);
            AlertBrush = BrushFromRgb(255, 54, 74);
            IconBackgroundBrush = BrushFromArgb(132, 28, 4, 10);
            OnlineBrush = BrushFromRgb(255, 54, 74);
            OfflineBrush = BrushFromRgb(118, 124, 134);
            SetCrosshairBrushes(214, 31, 53, 255, 54, 74);
            return;
        }

        if (theme == OverlayVisualTheme.Anvil)
        {
            PanelBackgroundBrush = BrushFromArgb(190, 0, 18, 14);
            PanelBorderBrush = BrushFromRgb(0, 255, 141);
            TitleBrush = BrushFromRgb(78, 255, 171);
            TextBrush = BrushFromRgb(229, 255, 242);
            MutedBrush = BrushFromRgb(120, 221, 173);
            AlertBrush = BrushFromRgb(208, 255, 0);
            IconBackgroundBrush = BrushFromArgb(120, 0, 42, 28);
            OnlineBrush = BrushFromRgb(121, 255, 92);
            OfflineBrush = BrushFromRgb(255, 92, 76);
            SetCrosshairBrushes(78, 255, 171, 208, 255, 0);
            return;
        }

        if (theme == OverlayVisualTheme.Drake)
        {
            PanelBackgroundBrush = BrushFromArgb(188, 22, 10, 0);
            PanelBorderBrush = BrushFromRgb(255, 138, 18);
            TitleBrush = BrushFromRgb(255, 178, 48);
            TextBrush = BrushFromRgb(255, 236, 196);
            MutedBrush = BrushFromRgb(230, 151, 62);
            AlertBrush = BrushFromRgb(255, 222, 89);
            IconBackgroundBrush = BrushFromArgb(132, 52, 22, 0);
            OnlineBrush = BrushFromRgb(255, 190, 52);
            OfflineBrush = BrushFromRgb(196, 72, 48);
            SetCrosshairBrushes(255, 178, 48, 255, 222, 89);
            return;
        }

        if (theme == OverlayVisualTheme.Argo)
        {
            PanelBackgroundBrush = BrushFromArgb(184, 23, 12, 3);
            PanelBorderBrush = BrushFromRgb(255, 111, 55);
            TitleBrush = BrushFromRgb(255, 132, 73);
            TextBrush = BrushFromRgb(255, 235, 211);
            MutedBrush = BrushFromRgb(255, 167, 113);
            AlertBrush = BrushFromRgb(142, 255, 116);
            IconBackgroundBrush = BrushFromArgb(118, 64, 22, 8);
            OnlineBrush = BrushFromRgb(125, 255, 126);
            OfflineBrush = BrushFromRgb(255, 78, 61);
            SetCrosshairBrushes(255, 132, 73, 142, 255, 116);
            return;
        }

        if (theme == OverlayVisualTheme.Musashi)
        {
            PanelBackgroundBrush = BrushFromArgb(188, 20, 17, 5);
            PanelBorderBrush = BrushFromRgb(255, 212, 98);
            TitleBrush = BrushFromRgb(255, 228, 128);
            TextBrush = BrushFromRgb(255, 246, 214);
            MutedBrush = BrushFromRgb(131, 242, 221);
            AlertBrush = BrushFromRgb(91, 255, 230);
            IconBackgroundBrush = BrushFromArgb(124, 48, 40, 12);
            OnlineBrush = BrushFromRgb(94, 255, 225);
            OfflineBrush = BrushFromRgb(255, 111, 95);
            SetCrosshairBrushes(255, 228, 128, 91, 255, 230);
            return;
        }

        if (theme == OverlayVisualTheme.Mirai)
        {
            PanelBackgroundBrush = BrushFromArgb(184, 5, 20, 30);
            PanelBorderBrush = BrushFromRgb(83, 196, 255);
            TitleBrush = BrushFromRgb(134, 225, 255);
            TextBrush = BrushFromRgb(235, 250, 255);
            MutedBrush = BrushFromRgb(122, 191, 220);
            AlertBrush = BrushFromRgb(255, 92, 72);
            IconBackgroundBrush = BrushFromArgb(120, 8, 44, 64);
            OnlineBrush = BrushFromRgb(105, 255, 218);
            OfflineBrush = BrushFromRgb(255, 91, 74);
            SetCrosshairBrushes(134, 225, 255, 255, 92, 72);
            return;
        }

        if (theme == OverlayVisualTheme.Crusader)
        {
            PanelBackgroundBrush = BrushFromArgb(178, 4, 16, 34);
            PanelBorderBrush = BrushFromRgb(20, 145, 255);
            TitleBrush = BrushFromRgb(110, 205, 255);
            TextBrush = BrushFromRgb(240, 250, 255);
            MutedBrush = BrushFromRgb(146, 202, 255);
            AlertBrush = BrushFromRgb(84, 255, 107);
            IconBackgroundBrush = BrushFromArgb(110, 3, 32, 68);
            OnlineBrush = BrushFromRgb(97, 255, 126);
            OfflineBrush = BrushFromRgb(255, 104, 122);
            SetCrosshairBrushes(110, 205, 255, 84, 255, 107);
            return;
        }

        if (theme == OverlayVisualTheme.Aegis)
        {
            PanelBackgroundBrush = BrushFromArgb(186, 0, 18, 16);
            PanelBorderBrush = BrushFromRgb(55, 224, 214);
            TitleBrush = BrushFromRgb(84, 245, 232);
            TextBrush = BrushFromRgb(224, 255, 250);
            MutedBrush = BrushFromRgb(112, 201, 193);
            AlertBrush = BrushFromRgb(255, 51, 41);
            IconBackgroundBrush = BrushFromArgb(118, 0, 44, 42);
            OnlineBrush = BrushFromRgb(92, 255, 185);
            OfflineBrush = BrushFromRgb(255, 63, 55);
            SetCrosshairBrushes(84, 245, 232, 255, 51, 41);
            return;
        }

        if (theme == OverlayVisualTheme.Rsi)
        {
            PanelBackgroundBrush = BrushFromArgb(184, 20, 12, 34);
            PanelBorderBrush = BrushFromRgb(150, 143, 255);
            TitleBrush = BrushFromRgb(214, 201, 255);
            TextBrush = BrushFromRgb(250, 246, 255);
            MutedBrush = BrushFromRgb(187, 166, 220);
            AlertBrush = BrushFromRgb(255, 151, 58);
            IconBackgroundBrush = BrushFromArgb(124, 35, 22, 64);
            OnlineBrush = BrushFromRgb(116, 238, 210);
            OfflineBrush = BrushFromRgb(255, 112, 86);
            SetCrosshairBrushes(214, 201, 255, 255, 151, 58);
            return;
        }

        if (theme == OverlayVisualTheme.Origin)
        {
            PanelBackgroundBrush = BrushFromArgb(178, 7, 17, 28);
            PanelBorderBrush = BrushFromRgb(88, 170, 255);
            TitleBrush = BrushFromRgb(176, 219, 255);
            TextBrush = BrushFromRgb(245, 250, 255);
            MutedBrush = BrushFromRgb(132, 185, 232);
            AlertBrush = BrushFromRgb(255, 96, 83);
            IconBackgroundBrush = BrushFromArgb(116, 16, 36, 58);
            OnlineBrush = BrushFromRgb(135, 255, 180);
            OfflineBrush = BrushFromRgb(255, 104, 94);
            SetCrosshairBrushes(176, 219, 255, 255, 96, 83);
            return;
        }

        if (theme == OverlayVisualTheme.Aopoa)
        {
            PanelBackgroundBrush = BrushFromArgb(182, 4, 28, 30);
            PanelBorderBrush = BrushFromRgb(77, 255, 225);
            TitleBrush = BrushFromRgb(126, 255, 237);
            TextBrush = BrushFromRgb(230, 255, 250);
            MutedBrush = BrushFromRgb(116, 211, 198);
            AlertBrush = BrushFromRgb(171, 255, 67);
            IconBackgroundBrush = BrushFromArgb(122, 0, 58, 62);
            OnlineBrush = BrushFromRgb(156, 255, 77);
            OfflineBrush = BrushFromRgb(255, 72, 64);
            SetCrosshairBrushes(126, 255, 237, 171, 255, 67);
            return;
        }

        if (theme == OverlayVisualTheme.Esperia)
        {
            PanelBackgroundBrush = BrushFromArgb(184, 30, 6, 20);
            PanelBorderBrush = BrushFromRgb(255, 60, 78);
            TitleBrush = BrushFromRgb(255, 92, 112);
            TextBrush = BrushFromRgb(255, 228, 236);
            MutedBrush = BrushFromRgb(211, 125, 162);
            AlertBrush = BrushFromRgb(168, 77, 255);
            IconBackgroundBrush = BrushFromArgb(126, 70, 8, 34);
            OnlineBrush = BrushFromRgb(255, 108, 128);
            OfflineBrush = BrushFromRgb(152, 74, 255);
            SetCrosshairBrushes(255, 92, 112, 168, 77, 255);
            return;
        }

        if (theme == OverlayVisualTheme.Gatac)
        {
            PanelBackgroundBrush = BrushFromArgb(184, 24, 10, 32);
            PanelBorderBrush = BrushFromRgb(255, 176, 210);
            TitleBrush = BrushFromRgb(255, 205, 230);
            TextBrush = BrushFromRgb(255, 238, 246);
            MutedBrush = BrushFromRgb(203, 147, 221);
            AlertBrush = BrushFromRgb(255, 122, 76);
            IconBackgroundBrush = BrushFromArgb(124, 54, 18, 64);
            OnlineBrush = BrushFromRgb(255, 190, 230);
            OfflineBrush = BrushFromRgb(255, 117, 76);
            SetCrosshairBrushes(255, 205, 230, 255, 122, 76);
            return;
        }

        PanelBackgroundBrush = BrushFromArgb(176, 5, 10, 17);
        PanelBorderBrush = BrushFromRgb(69, 174, 255);
        TitleBrush = BrushFromRgb(83, 190, 255);
        TextBrush = BrushFromRgb(235, 247, 255);
        MutedBrush = BrushFromRgb(142, 187, 220);
        AlertBrush = BrushFromRgb(255, 240, 0);
        IconBackgroundBrush = BrushFromRgb(4, 16, 28);
        OnlineBrush = BrushFromRgb(121, 255, 158);
        OfflineBrush = BrushFromRgb(255, 105, 105);
        SetCrosshairBrushes(235, 247, 255, 255, 240, 0);
    }

    private void SetCrosshairBrushes(byte red, byte green, byte blue, byte alertRed, byte alertGreen, byte alertBlue)
    {
        CrosshairBrush = BrushFromArgb(215, red, green, blue);
        CrosshairAlertBrush = BrushFromArgb(225, alertRed, alertGreen, alertBlue);
    }

    private static SolidColorBrush BrushFromRgb(byte red, byte green, byte blue)
    {
        var brush = new SolidColorBrush(Color.FromRgb(red, green, blue));
        brush.Freeze();
        return brush;
    }

    private static SolidColorBrush BrushFromArgb(byte alpha, byte red, byte green, byte blue)
    {
        var brush = new SolidColorBrush(Color.FromArgb(alpha, red, green, blue));
        brush.Freeze();
        return brush;
    }

    private static bool TryParseHexColor(string? value, out Color color)
    {
        color = default;
        var text = value?.Trim();
        if (string.IsNullOrWhiteSpace(text))
        {
            return false;
        }

        if (text.StartsWith('#'))
        {
            text = text[1..];
        }

        if (text.Length == 3)
        {
            text = string.Concat(text.Select(ch => $"{ch}{ch}"));
        }

        if (text.Length == 6 &&
            byte.TryParse(text[..2], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var red) &&
            byte.TryParse(text.Substring(2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var green) &&
            byte.TryParse(text.Substring(4, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var blue))
        {
            color = Color.FromRgb(red, green, blue);
            return true;
        }

        return false;
    }

    private void RefreshSquads(
        IEnumerable<PlayerRow> players,
        OverlayDisplaySettings settings,
        bool zh,
        bool hasFleet,
        PlayerPresenceKind localPresence,
        string localShard,
        OverlaySceneContext sceneContext)
    {
        Squads.Clear();
        CompactSquads.Clear();
        var playerRows = players.ToArray();
        var overview = OverlayOverviewProjection.Project(
            playerRows,
            sceneContext,
            hasFleet,
            localPresence,
            localShard,
            _rosterLanguage);
        SquadsTitle = overview.Title;
        SquadStatusPrimaryName = overview.Primary;
        SquadStatusSummary = overview.Summary;
        SquadStatusServerSummary = overview.ServerSummary;
        SquadStatusFocusLine = overview.Focus;
        SquadStatusSecondaryLine = overview.Secondary;
        OverviewLocationPlaceholder = overview.LocationPlaceholder;
        OverviewLocationPlaceholderMetric = overview.LocationPlaceholderMetric;
        SquadStatusBrush = overview.StatusBrush;
        FleetOverviewVisibility = Visibility.Visible;
        FleetOverviewFocusVisibility = !string.IsNullOrWhiteSpace(overview.Focus)
            ? Visibility.Visible
            : Visibility.Collapsed;
        OverviewLocationPlaceholderVisibility = overview.TopLocations.Count == 0 &&
                                                !string.IsNullOrWhiteSpace(overview.LocationPlaceholder)
            ? Visibility.Visible
            : Visibility.Collapsed;
        PartyOverviewVisibility = Visibility.Collapsed;
        OverviewTopLocations = overview.TopLocations;
        RealtimeStatusUnknown = overview.RealtimeStatusUnknown;
        RoomSameServerCount = overview.RoomSameServerCount;
        OverviewFacts = overview.Facts;
        ApplyOverviewPanelLayout(
            settings.SquadStatusDisplayMode,
            _overviewPanelWidth,
            _overviewPanelHeight);
    }

    private static string FormatFleetOnlineSummary(IReadOnlyCollection<PlayerRow> players, bool zh)
    {
        var online = players.Count(IsGamePresence);
        return zh
            ? $"游戏中 {online.ToString(CultureInfo.InvariantCulture)} / {players.Count.ToString(CultureInfo.InvariantCulture)}"
            : $"In game {online.ToString(CultureInfo.InvariantCulture)} / {players.Count.ToString(CultureInfo.InvariantCulture)}";
    }

    private static string ResolveDominantServerSummary(IReadOnlyCollection<PlayerRow> players, string? localShard, bool zh)
    {
        var onlinePlayers = players
            .Where(IsGamePresence)
            .ToArray();
        if (onlinePlayers.Length == 0)
        {
            return zh ? "无人处于游戏中" : "No one in game";
        }

        var primary = ResolveDominantServerGroup(players, localShard);
        if (primary is null)
        {
            return zh ? "服务器待确认" : "Server pending";
        }

        return zh
            ? $"{GameServerRegionPresentation.ResolveRegion(primary.Value.Region, zh)} · {primary.Value.Count.ToString(CultureInfo.InvariantCulture)}人"
            : $"{GameServerRegionPresentation.ResolveRegion(primary.Value.Region, zh)} · {primary.Value.Count.ToString(CultureInfo.InvariantCulture)}";
    }

    private static (string Region, int Count)? ResolveDominantServerGroup(IReadOnlyCollection<PlayerRow> players, string? localShard)
    {
        var onlinePlayers = players
            .Where(IsGamePresence)
            .ToArray();
        var groups = onlinePlayers
            .Select(player => TryGetOverlayPlayerServerRegion(player, localShard))
            .Where(region => !string.IsNullOrWhiteSpace(region))
            .GroupBy(region => region!, StringComparer.OrdinalIgnoreCase)
            .Select(group => new
            {
                Region = group.First()!,
                Count = group.Count()
            })
            .OrderByDescending(group => group.Count)
            .ThenBy(group => group.Region, StringComparer.CurrentCulture)
            .ToArray();

        if (groups.Length == 0)
        {
            return null;
        }

        var primary = groups[0];
        return (primary.Region, primary.Count);
    }

    private static string FormatSameServerLine(IReadOnlyCollection<PlayerRow> players, string? localShard, bool zh)
    {
        if (string.IsNullOrWhiteSpace(localShard))
        {
            return zh ? "与你同服务器 未进入服务器" : "Same server unavailable";
        }

        var sameServerCount = players.Count(player =>
            !player.IsSelf &&
            IsGamePresence(player) &&
            IsPlayerOnLocalServer(player, localShard));
        return zh
            ? $"与你同服务器 {sameServerCount.ToString(CultureInfo.InvariantCulture)} 人"
            : $"Same server {sameServerCount.ToString(CultureInfo.InvariantCulture)}";
    }

    private static bool IsPlayerOnLocalServer(PlayerRow player, string? localShard)
    {
        if (player.IsSelf)
        {
            return true;
        }

        return IsSameOverlayShard(player.ServerShard, localShard) ||
               ContainsOverlayShard(player.RawLocation, localShard) ||
               ContainsOverlayShard(player.Location, localShard);
    }

    private static bool IsSameOverlayShard(string? playerShard, string? localShard)
    {
        return !string.IsNullOrWhiteSpace(playerShard) &&
               !string.IsNullOrWhiteSpace(localShard) &&
               playerShard.Equals(localShard, StringComparison.OrdinalIgnoreCase);
    }

    private static string? TryGetOverlayPlayerServerRegion(PlayerRow player, string? localShard, bool sharedFieldsOnly = false)
    {
        var localRegion = NormalizeOverlayServerRegion(MapOverlayGameServerRegion(localShard));
        // A privacy-projected source (the main fleet) keeps the viewer's own row as shared.
        if (player.IsSelf && !sharedFieldsOnly && !string.IsNullOrWhiteSpace(localRegion))
        {
            return localRegion;
        }

        if ((IsSameOverlayShard(player.ServerShard, localShard) ||
             ContainsOverlayShard(player.RawLocation, localShard) ||
             ContainsOverlayShard(player.Location, localShard)) &&
            !string.IsNullOrWhiteSpace(localRegion))
        {
            return localRegion;
        }

        var shardRegion = GameServerRegionPresentation.ResolveCode(player.ServerShard);
        if (!string.IsNullOrWhiteSpace(shardRegion))
        {
            return shardRegion;
        }

        // Compare and group canonical region codes. Localize only when rendering
        // so shared US and local 美服 do not split groups or create fake changes.
        var syncedRegion = NormalizeOverlayServerRegion(player.ServerRegion);
        if (!string.IsNullOrWhiteSpace(syncedRegion))
        {
            return syncedRegion;
        }

        return TryExtractOverlayServerRegion(player.RawLocation) ??
               TryExtractOverlayServerRegion(player.Location);
    }

    private static bool ContainsOverlayShard(string? value, string? localShard)
    {
        return !string.IsNullOrWhiteSpace(value) &&
               !string.IsNullOrWhiteSpace(localShard) &&
               value.Contains(localShard, StringComparison.OrdinalIgnoreCase);
    }

    private static string? TryExtractOverlayServerRegion(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return null;
        }

        var text = value.Trim();
        if (text.Equals("Unknown", StringComparison.OrdinalIgnoreCase) ||
            text.Equals("未知", StringComparison.OrdinalIgnoreCase) ||
            text.Equals("等待确认", StringComparison.OrdinalIgnoreCase) ||
            text.Equals("仅游戏中显示", StringComparison.OrdinalIgnoreCase) ||
            text.Equals("未连接", StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        return GameServerRegionPresentation.ResolveCode(text);
    }

    private static string? NormalizeOverlayServerRegion(string? region)
    {
        return GameServerRegionPresentation.ResolveCode(region);
    }

    private static string MapOverlayGameServerRegion(string? shard) =>
        GameServerRegionPresentation.ResolveCode(shard) ?? "未知";

    private void OnChanged(string propertyName)
    {
        PropertyChanged?.Invoke(this, new System.ComponentModel.PropertyChangedEventArgs(propertyName));
    }

    private void SetProperty<T>(ref T field, T value, [CallerMemberName] string propertyName = "")
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return;
        }

        field = value;
        OnChanged(propertyName);
    }

    private static string FormatMemberName(PlayerRow player, OverlayMemberNameMode mode)
    {
        var callsign = string.IsNullOrWhiteSpace(player.Callsign) ? player.Name : player.Callsign;
        return mode switch
        {
            OverlayMemberNameMode.CallsignOnly => callsign,
            OverlayMemberNameMode.GameNameOnly => player.Name,
            _ => callsign.Equals(player.Name, StringComparison.OrdinalIgnoreCase)
                ? player.Name
                : $"{callsign} ({player.Name})"
        };
    }

}

public sealed record OverlaySquadRow(
    string Name,
    string Icon,
    string DetailLine,
    string SummaryLine,
    System.Windows.Media.Brush StatusBrush,
    string? EmblemPath,
    Visibility IconVisibility,
    Visibility IconTextVisibility,
    bool IsPartyRoomIcon = false)
{
    public Visibility StandardIconVisibility =>
        IconVisibility == Visibility.Visible && !IsPartyRoomIcon
            ? Visibility.Visible
            : Visibility.Collapsed;

    public Visibility PartyRoomIconVisibility =>
        IconVisibility == Visibility.Visible && IsPartyRoomIcon
            ? Visibility.Visible
            : Visibility.Collapsed;

    public Visibility EmblemVisibility =>
        StandardIconVisibility == Visibility.Visible && !string.IsNullOrWhiteSpace(EmblemPath)
            ? Visibility.Visible
            : Visibility.Collapsed;
}

public sealed record OverlayMemberRow(
    string DisplayName,
    string Status,
    string Ship,
    string Location,
    System.Windows.Media.Brush StatusBrush,
    string LocationToolTip)
{
    // Member rows only; summary and empty rows leave these unset.
    internal string? Key { get; init; }
    internal PlayerPresenceKind? Presence { get; init; }
    internal OverlayRosterGroup? Group { get; init; }
    internal DateTimeOffset? CueStartedAtUtc { get; init; }
    /// <summary>The local player's own row (the visor draws the local health on it).</summary>
    internal bool IsSelf { get; init; }
    internal bool SelfInvisible { get; init; }
}

internal enum OverlayLocationMergePhase
{
    None,
    Provisional,
    Confirmed
}

public sealed class OverlayEventNotificationRow : System.ComponentModel.INotifyPropertyChanged
{
    internal string ChatSourceKey { get; init; } = "";
    internal long? ChatSequence { get; init; }
    internal DateTimeOffset? ChatAuthorValidUntil { get; set; }
    internal string ChatAnonymousTitle { get; set; } = "";
    internal OverlayChatRowSource ChatSource { get; private set; }
    private string _chatSenderTitle = "";
    private Brush? _chatSenderAccent;

    // Author projection changes never renew or restart this card's playback.
    internal void RefreshChatAuthor(string senderTitle, Brush senderAccent, OverlayChatRowSource source, bool showSender)
    {
        _chatSenderTitle = senderTitle;
        _chatSenderAccent = senderAccent;
        RefreshChatSource(source, showSender);
    }

    internal void RefreshChatSource(OverlayChatRowSource source, bool showSender)
    {
        ChatSource = source;
        var label = OverlayViewModel.ShortChatSource(source.Label);
        var title = label is null ? _chatSenderTitle : showSender && _chatSenderTitle.Length > 0 ? $"{label} · {_chatSenderTitle}" : label;
        var accent = source.Color is { } color ? new SolidColorBrush(color) : _chatSenderAccent ?? AccentBrush;
        if (_title != title) { _title = title; OnChanged(nameof(Title)); }
        if (_accentBrush.ToString() != accent.ToString()) { _accentBrush = accent; OnChanged(nameof(AccentBrush)); }
    }
    private const double EnterDurationMs = 430;
    private const double ExitDurationMs = 320;

    private OverlayEventNotificationMotion _motion = OverlayEventNotificationMotion.None;
    private DateTimeOffset _motionStartedAt = DateTimeOffset.MinValue;
    private double _motionStartOffsetX;
    private double _motionEndOffsetX;
    private double _motionStartOpacity = 1;
    private double _motionEndOpacity = 1;
    private double _slideOffsetX;
    private double _rowOpacity = 1;
    private double _motionProgress = 1;
    private DateTimeOffset _barrageStartedAt = DateTimeOffset.MinValue;
    private TimeSpan _barrageDuration = TimeSpan.Zero;
    private int _barrageLane = -1;
    private bool _barrageActive;
    private bool _removeImmediately;
    private string _title;
    private string _detail;
    private string _timestamp;
    private System.Windows.Media.Brush _accentBrush;

    public OverlayEventNotificationRow(
        string title,
        string detail,
        string timestamp,
        System.Windows.Media.Brush accentBrush,
        DateTimeOffset expiresAt,
        OverlayEventNotificationTypes eventType)
    {
        _title = title;
        _detail = detail;
        _timestamp = timestamp;
        _accentBrush = accentBrush;
        ExpiresAt = expiresAt;
        EventType = eventType;
    }

    public event System.ComponentModel.PropertyChangedEventHandler? PropertyChanged;

    public string Title => _title;

    public string Detail => _detail;

    internal string? ContractMarkup { get; init; }
    internal int NameLength { get; set; }
    internal Func<IReadOnlyList<PlayerRow>, OverlayEventDetail>? CurrentDetail { get; set; }

    internal bool RefreshCurrentDetail(IReadOnlyList<PlayerRow> authorizedPlayers)
    {
        if (CurrentDetail is null) return false;
        var detail = CurrentDetail(authorizedPlayers);
        if (detail.Text == _detail && detail.NameLength == NameLength) return false;
        _detail = detail.Text;
        NameLength = detail.NameLength;
        OnChanged(nameof(Detail));
        return true;
    }

    public string Timestamp => _timestamp;

    public System.Windows.Media.Brush AccentBrush => _accentBrush;

    public OverlayEventNotificationTypes EventType { get; }
    internal bool IsDeviceLocal { get; set; }
    /// <summary>A loss (death, downed) rather than a gain: the visor colours its title red (11-12).</summary>
    internal bool Negative { get; set; }

    public DateTimeOffset ExpiresAt { get; set; }

    internal string? MergeKey { get; private set; }

    internal OverlayLocationMergePhase MergePhase { get; private set; }

    internal DateTimeOffset MergeUpdatedAt { get; private set; }
    internal OverlayAppearanceActivity AppearanceActivity { get; private set; }

    internal void ConfigureMerge(
        string? mergeKey,
        OverlayLocationMergePhase mergePhase,
        DateTimeOffset updatedAt)
    {
        MergeKey = mergeKey;
        MergePhase = mergePhase;
        MergeUpdatedAt = updatedAt;
        AppearanceActivity = OverlayAppearanceActivity.Create(updatedAt);
    }

    internal void MergeContent(
        string title,
        string detail,
        string timestamp,
        System.Windows.Media.Brush accentBrush,
        OverlayLocationMergePhase mergePhase,
        DateTimeOffset updatedAt,
        DateTimeOffset expiresAt,
        int nameLength = 0)
    {
        _title = title;
        _detail = detail;
        NameLength = nameLength;
        _timestamp = timestamp;
        _accentBrush = accentBrush;
        MergePhase = mergePhase;
        MergeUpdatedAt = updatedAt;
        ExpiresAt = expiresAt;
        AppearanceActivity = OverlayAppearanceActivity.Create(updatedAt);
        OnChanged(nameof(Title));
        OnChanged(nameof(Detail));
        OnChanged(nameof(Timestamp));
        OnChanged(nameof(AccentBrush));
    }

    public bool IsExiting => _motion == OverlayEventNotificationMotion.Exiting;

    public bool IsEntering => _motion == OverlayEventNotificationMotion.Entering;

    public bool IsAnimating => _motion != OverlayEventNotificationMotion.None || _barrageActive;

    public bool IsBarrageActive => _barrageActive;

    public DateTimeOffset BarrageStartedAtUtc => _barrageStartedAt;

    public double BarrageDurationSeconds => _barrageDuration.TotalSeconds;

    public int BarrageLane
    {
        get => _barrageLane;
        private set
        {
            if (_barrageLane == value)
            {
                return;
            }

            _barrageLane = value;
            OnChanged(nameof(BarrageLane));
        }
    }

    public double MotionProgress
    {
        get => _motionProgress;
        private set => SetProperty(ref _motionProgress, value);
    }

    public double SlideOffsetX
    {
        get => _slideOffsetX;
        private set => SetProperty(ref _slideOffsetX, value);
    }

    public double RowOpacity
    {
        get => _rowOpacity;
        private set => SetProperty(ref _rowOpacity, value);
    }

    public void BeginEnter(DateTimeOffset now, double offsetX)
    {
        StartMotion(OverlayEventNotificationMotion.Entering, now, offsetX, 0, 0, 1);
    }

    public void BeginExit(DateTimeOffset now, double offsetX)
    {
        if (_motion == OverlayEventNotificationMotion.Exiting)
        {
            return;
        }

        StartMotion(OverlayEventNotificationMotion.Exiting, now, SlideOffsetX, offsetX, RowOpacity, 0);
    }

    public void SetBarrageLane(int lane)
    {
        BarrageLane = Math.Max(0, lane);
        _barrageActive = false;
        OnChanged(nameof(IsBarrageActive));
        OnChanged(nameof(IsAnimating));
    }

    public void BeginBarrage(DateTimeOffset now, double durationSeconds, int lane)
    {
        _motion = OverlayEventNotificationMotion.None;
        _removeImmediately = false;
        _barrageStartedAt = now;
        _barrageDuration = TimeSpan.FromSeconds(Math.Clamp(durationSeconds, 2, 30));
        _barrageActive = true;
        BarrageLane = Math.Max(0, lane);
        SlideOffsetX = 0;
        RowOpacity = 1;
        OnChanged(nameof(IsBarrageActive));
        OnChanged(nameof(IsAnimating));
    }

    public bool AdvanceBarrage(DateTimeOffset now)
    {
        if (!_barrageActive)
        {
            return false;
        }

        if (now - _barrageStartedAt < _barrageDuration)
        {
            return false;
        }

        _barrageActive = false;
        OnChanged(nameof(IsBarrageActive));
        OnChanged(nameof(IsAnimating));
        return true;
    }

    public bool AdvanceAnimation(DateTimeOffset now, double scale,
        double enterDurationMs = EnterDurationMs, double exitDurationMs = ExitDurationMs)
    {
        if (_removeImmediately)
        {
            return true;
        }

        if (_motion == OverlayEventNotificationMotion.None)
        {
            return false;
        }

        var durationMs = Math.Clamp(_motion == OverlayEventNotificationMotion.Exiting ? exitDurationMs : enterDurationMs, 1, 2000) *
                         Math.Clamp(scale, 0.35, 2.0);
        var progress = durationMs <= 1
            ? 1
            : Math.Clamp((now - _motionStartedAt).TotalMilliseconds / durationMs, 0, 1);
        var eased = EaseOutCubic(progress);
        MotionProgress = progress;
        SlideOffsetX = Lerp(_motionStartOffsetX, _motionEndOffsetX, eased);
        RowOpacity = Lerp(_motionStartOpacity, _motionEndOpacity, eased);

        if (progress < 1)
        {
            return false;
        }

        if (_motion == OverlayEventNotificationMotion.Exiting)
        {
            return true;
        }

        _motion = OverlayEventNotificationMotion.None;
        SlideOffsetX = 0;
        RowOpacity = 1;
        MotionProgress = 1;
        OnChanged(nameof(IsEntering));
        OnChanged(nameof(IsAnimating));
        return false;
    }

    public void MarkForImmediateRemoval()
    {
        _motion = OverlayEventNotificationMotion.Exiting;
        _barrageActive = false;
        _removeImmediately = true;
        MotionProgress = 1;
        OnChanged(nameof(IsExiting));
        OnChanged(nameof(IsEntering));
        OnChanged(nameof(IsAnimating));
    }

    public bool CompleteMotionImmediately()
    {
        if (_barrageActive)
        {
            _barrageActive = false;
            OnChanged(nameof(IsBarrageActive));
            OnChanged(nameof(IsAnimating));
            return false;
        }

        if (_motion == OverlayEventNotificationMotion.Exiting || _removeImmediately)
        {
            return true;
        }

        _motion = OverlayEventNotificationMotion.None;
        SlideOffsetX = 0;
        RowOpacity = 1;
        MotionProgress = 1;
        OnChanged(nameof(IsExiting));
        OnChanged(nameof(IsEntering));
        OnChanged(nameof(IsAnimating));
        return false;
    }

    private void StartMotion(
        OverlayEventNotificationMotion motion,
        DateTimeOffset now,
        double startOffsetX,
        double endOffsetX,
        double startOpacity,
        double endOpacity)
    {
        _motion = motion;
        _removeImmediately = false;
        _motionStartedAt = now;
        _motionStartOffsetX = startOffsetX;
        _motionEndOffsetX = endOffsetX;
        _motionStartOpacity = startOpacity;
        _motionEndOpacity = endOpacity;
        SlideOffsetX = startOffsetX;
        RowOpacity = startOpacity;
        MotionProgress = 0;
        OnChanged(nameof(IsExiting));
        OnChanged(nameof(IsEntering));
        OnChanged(nameof(IsAnimating));
    }

    private static double EaseOutCubic(double value)
    {
        var inverse = 1 - Math.Clamp(value, 0, 1);
        return 1 - inverse * inverse * inverse;
    }

    private static double Lerp(double from, double to, double progress)
    {
        return from + (to - from) * progress;
    }

    private void SetProperty(ref double field, double value, [CallerMemberName] string? propertyName = null)
    {
        if (Math.Abs(field - value) < 0.01)
        {
            return;
        }

        field = value;
        OnChanged(propertyName);
    }

    private void OnChanged([CallerMemberName] string? propertyName = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
    }

    private enum OverlayEventNotificationMotion
    {
        None,
        Entering,
        Exiting
    }
}
