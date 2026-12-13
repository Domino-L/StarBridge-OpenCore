using System.Reflection;
using System.Windows;
using System.Windows.Threading;
using StarBridge.Core.Presence;

namespace StarBridge.Desktop.Tests;

internal static class OverlayHudPresentWithoutRendererTests
{
    private const BindingFlags PrivateInstance = BindingFlags.Instance | BindingFlags.NonPublic;

    internal static void Run()
    {
        var completion = new TaskCompletionSource();
        var thread = new Thread(() =>
        {
            try
            {
                var dispatcher = Dispatcher.CurrentDispatcher;
                try
                {
                    VerifyPresentation(dispatcher, rendererAvailable: false);
                    VerifyPresentation(dispatcher, rendererAvailable: true);
                }
                finally
                {
                    dispatcher.InvokeShutdown();
                }

                completion.SetResult();
            }
            catch (Exception error)
            {
                completion.SetException(error);
            }
        }) { IsBackground = true, Name = "HUD presentation regression" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Check(thread.Join(TimeSpan.FromSeconds(10)), "HUD presentation test dispatcher did not finish.");
        completion.Task.GetAwaiter().GetResult();
        Console.WriteLine("PASS HUD presentation: missing dispatcher rolls back three items; active dispatcher accepts them.");
    }

    private static void VerifyPresentation(Dispatcher dispatcher, bool rendererAvailable)
    {
        const string eventTitle = "Room invite";
        const string eventDetail = "Synthetic invitation";
        const string directTitle = "Direct message";
        const string directDetail = "Synthetic direct message";
        var settings = OverlayDisplaySettings.Default with
        {
            ShowNotice = true,
            ShowChat = true,
            ChatDisplayMode = OverlayChatDisplayMode.FullScreenBarrage,
            ShowEventNotifications = false,
            EnableStartupTransition = false,
            AnimationFrameRate = OverlayAnimationFrameRate.Off
        };
        using var window = new OverlayCompositionHudWindow(new OverlayAuthorizedRoster([]), [],
            OverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload), settings,
            OverlayRosterSelectionSettings.Default, "en", false, new OverlayCommandState(null, null, null, null, null, null),
            PlayerPresenceKind.AppOnline, "", new Rect(0, 0, 1920, 1080),
            OverlayStartupTransitionContext.ForLanguage("en"), OverlaySceneContext.Local(settings.ScenePreference));

        var dispatcherField = WindowField("_renderDispatcher");
        Check(dispatcherField.GetValue(window) is null, "The unshown HUD should have no render dispatcher.");
        if (rendererAvailable)
        {
            // Use the fixture's STA dispatcher to process real render callbacks without opening a HUD surface.
            var render = typeof(OverlayCompositionHudWindow).GetMethod("RenderAnimationFrame", PrivateInstance)!
                .CreateDelegate<Action>(window);
            WindowField("_frameScheduler").SetValue(window, new OverlayFrameScheduler(dispatcher, render));
            dispatcherField.SetValue(window, dispatcher);
        }

        var scenario = rendererAvailable ? "Active dispatcher" : "Missing dispatcher";
        var model = (OverlayViewModel)WindowField("_viewModel").GetValue(window)!;
        Check(window.TryShowLiveCommunicationEvent(Guid.NewGuid(), eventTitle, eventDetail) == rendererAvailable,
            $"{scenario}: unexpected live communication event result.");
        Check(model.LiveReminderActive == rendererAvailable &&
            model.FleetNoticeTitle == (rendererAvailable ? eventTitle : "") &&
            model.FleetNotice == (rendererAvailable ? eventDetail : ""),
            $"{scenario}: unexpected live communication event state.");

        Check(model.ChatDisplayMode == OverlayChatDisplayMode.FullScreenBarrage, "The fixture must use barrage mode.");
        Check(window.ShowDirectMessage(Guid.NewGuid(), directTitle, directDetail) == rendererAvailable,
            $"{scenario}: unexpected direct-message result.");
        Check(model.ChatMessages.SingleOrDefault()?.Detail == (rendererAvailable ? directDetail : null),
            $"{scenario}: unexpected direct-message barrage state.");

        var rally = new OverlayRallySlot(Guid.NewGuid(), "Fleet rally", "Synthetic rally", "Join", "Rally on",
            DateTimeOffset.UtcNow.AddMinutes(20), false, false);
        Check(window.ShowRally(rally) == rendererAvailable, $"{scenario}: unexpected rally result.");
        Check(Equals(WindowField("_rally").GetValue(window), rendererAvailable ? rally : null),
            $"{scenario}: unexpected rally slot state.");
        Check(WindowField("_rallyClock").GetValue(window) is DispatcherTimer clock && clock.IsEnabled == rendererAvailable,
            $"{scenario}: unexpected rally clock state.");

        if (rendererAvailable)
        {
            dispatcher.Invoke(() => { }, DispatcherPriority.Background);
            Check(WindowField("_drawFrameCalls").GetValue(window) is int draws && draws >= 3,
                "The active dispatcher should run the queued frame callbacks.");
        }
    }

    private static FieldInfo WindowField(string name) => typeof(OverlayCompositionHudWindow).GetField(name, PrivateInstance)!;

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
