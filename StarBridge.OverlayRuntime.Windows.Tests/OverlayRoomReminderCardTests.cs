using System.Reflection;
using System.Windows;
using System.Windows.Threading;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Overlay;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// The visor draws no room reminder on top, so it must report "not shown" and the client shows its card. It used to report
/// "shown" for any published frame, and a room invitation reached the player nowhere.
/// </summary>
internal static class OverlayRoomReminderCardTests
{
    private const BindingFlags PrivateInstance = BindingFlags.Instance | BindingFlags.NonPublic;

    internal static void Run()
    {
        // Away from the game the overlay never takes the reminder: the client's card is the only one.
        foreach (var (kind, reminder) in Reminders())
            Check(!NativeInformationOverlayRuntime.CanPresentReminder(reminder, OverlayDisplaySettings.Default with { ShowNotice = true },
                gameForeground: false, visible: true), $"{kind}: the overlay must not take it while the game is in the background.");
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            var dispatcher = Dispatcher.CurrentDispatcher;
            try
            {
                // The standard look does draw the reminder: it keeps the slot and no second card is needed.
                foreach (var (kind, reminder) in Reminders()) Verify(dispatcher, OverlaySkin.Default, null, kind, reminder, shown: true);
                foreach (var appearance in Enum.GetValues<OverlayVisorAppearance>())
                    foreach (var (kind, reminder) in Reminders()) Verify(dispatcher, OverlaySkin.Visor, appearance, kind, reminder, shown: false);
                // A source with nothing to show keeps its own line in the module, so nothing else is drawn there.
                foreach (var (kind, reminder) in Reminders()) Verify(dispatcher, OverlaySkin.Default, null, kind, reminder, shown: false, emptySource: true);
                foreach (var skin in new[] { OverlaySkin.Default, OverlaySkin.Visor })
                    foreach (var emptySource in new[] { false, true }) VerifyDirectMessage(dispatcher, skin, emptySource);
            }
            catch (Exception error) { failure = error; }
            finally { dispatcher.InvokeShutdown(); }
        }) { IsBackground = true, Name = "Room reminder card" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Check(thread.Join(TimeSpan.FromSeconds(60)), "The room reminder test did not finish.");
        if (failure is not null) throw new InvalidOperationException("Room reminder card: " + failure.Message, failure);
        Console.WriteLine("PASS Room reminder: every visor look leaves invitations, join requests and group invitations to the client's card; an empty source claims neither them nor a direct message.");
    }

    private static (string Kind, InformationOverlayReminder Reminder)[] Reminders() =>
    [
        ("room invitation", new(Guid.NewGuid(), 1, 0, "fullContent", () => true)),
        ("join request", new(Guid.NewGuid(), 0, 1, "fullContent", () => true)),
        ("group invitation", new(Guid.NewGuid(), 0, 0, "fullContent", () => true) { GroupInvitations = 1 }),
    ];

    private static void Verify(Dispatcher dispatcher, OverlaySkin skin, OverlayVisorAppearance? appearance, string kind,
        InformationOverlayReminder reminder, bool shown, bool emptySource = false)
    {
        using var window = Window(dispatcher, skin, appearance, emptySource);
        var name = $"{appearance?.ToString() ?? "standard look"}, {kind}{(emptySource ? ", empty source" : "")}";
        Check(NativeInformationOverlayRuntime.ShowRoomReminder(window, reminder, "zh") == shown,
            $"{name}: expected the overlay to report {(shown ? "shown" : "not shown")}.");
        var model = (OverlayViewModel)Field("_viewModel").GetValue(window)!;
        Check(model.LiveReminderActive == shown, $"{name}: the top slot must be {(shown ? "held" : "free")}.");
    }

    // Barrage is drawn over every look, but not while the chat source has nothing to show.
    private static void VerifyDirectMessage(Dispatcher dispatcher, OverlaySkin skin, bool emptySource)
    {
        using var window = Window(dispatcher, skin, null, emptySource);
        Check(window.ShowDirectMessage(Guid.NewGuid(), "Vega", "Fixture") == !emptySource,
            $"{skin}: a direct message must be reported {(emptySource ? "not shown: the chat source is empty" : "shown")}.");
        var model = (OverlayViewModel)Field("_viewModel").GetValue(window)!;
        Check(model.ChatMessages.Count == (emptySource ? 0 : 1), $"{skin}: unexpected direct-message rows.");
    }

    private static OverlayCompositionHudWindow Window(Dispatcher dispatcher, OverlaySkin skin, OverlayVisorAppearance? appearance, bool emptySource)
    {
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = skin, ShowNotice = true, ShowChat = true, ChatDisplayMode = OverlayChatDisplayMode.FullScreenBarrage,
            ShowEventNotifications = false, EnableStartupTransition = false,
            AnimationFrameRate = OverlayAnimationFrameRate.Off
        };
        var window = new OverlayCompositionHudWindow(new OverlayAuthorizedRoster([]), [],
            OverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload), settings,
            OverlayRosterSelectionSettings.Default, "zh", false, new OverlayCommandState(null, null, null, null, null, null),
            PlayerPresenceKind.AppOnline, "", new Rect(0, 0, 1920, 1080),
            OverlayStartupTransitionContext.ForLanguage("zh"), OverlaySceneContext.Local(settings.ScenePreference));
        if (appearance is { } look) window.VisorAppearanceOverride = look;
        // The render callbacks run on this thread, so a published frame is accepted without opening a HUD surface.
        var render = typeof(OverlayCompositionHudWindow).GetMethod("RenderAnimationFrame", PrivateInstance)!.CreateDelegate<Action>(window);
        Field("_frameScheduler").SetValue(window, new OverlayFrameScheduler(dispatcher, render));
        Field("_renderDispatcher").SetValue(window, dispatcher);
        if (emptySource)
        {
            var empty = new OverlayModuleScene(
                new OverlaySceneSnapshot([], false, OverlaySceneContext.Local(OverlayScenePreference.Auto)),
                new OverlayCommandState(null, null, null, null, null, null), [], null, false, null)
                { EmptyMessage = new OverlayModuleEmptyState("你现在不在房间里") };
            typeof(OverlayViewModel).GetField("_lastModules", PrivateInstance)!.SetValue(Field("_viewModel").GetValue(window),
                new OverlayModulePresentation(empty, empty, empty, empty, empty, "fixture"));
        }
        return window;
    }

    private static FieldInfo Field(string name) => typeof(OverlayCompositionHudWindow).GetField(name, PrivateInstance)!;

    private static void Check(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
}
