@{
    # Exact reviewed references only. No directory or whole-file exemptions.
    # Changing the target, message, arguments, or count requires review.
    # RegisterHotKey keeps the chord from other programs, so it stays behind an
    # off-by-default user choice in these files. Hooks have no allowance at all.
    # The only queue attachment: the menu's retry after Windows refuses it the foreground
    # with the game in front, released at once. The user's decision of 2026-11-01. Each
    # whole line must appear exactly once, so the attach and its release stay a pair inside
    # the one helper. The second file is a test fixture that does not ship.
    QueueAttachmentHelperFile = 'StarBridge.Flutter/windows/runner/menu_overlay_window.cpp'
    QueueAttachmentReferences = @{
        'StarBridge.Flutter/windows/runner/menu_overlay_window.cpp' = @(
            '      attached_(target && current != target && AttachThreadInput(current, target, TRUE)) {}'
            '  ~ScopedMenuThreadInput() { if (attached_) AttachThreadInput(current_, target_, FALSE); }'
        )
        # The notice that tells users about the call names it; text only, no call.
        'StarBridge.Flutter/lib/app/localization/help_support_strings.dart' = @(
            "const _menuFocusCall = 'AttachThreadInput';"
        )
        'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp' = @(
            '#define AttachThreadInput ProbeAttachThreadInput'
        )
    }
    # The menu screenshot tool captures only after a user click. The WPF file is the
    # old client's tool and is not in the installer.
    # A game handle is opened only here: once per new PID, query rights, closed at once.
    OpenProcessFile = 'StarBridge.HostRuntime/Presence/GameProcessSnapshot.cs'
    # Process.StartTime opens the process, so this stays out of every release path.
    TryGetStartFiles = @(
        'StarBridge.Desktop/StarCitizenProcessProbe.cs'
        'StarBridge.Desktop/MainWindow.RuntimePresence.cs'
    )
    ScreenCaptureFiles = @(
        'StarBridge.Flutter/windows/runner/menu_local_tools.cpp'
        'StarBridge.Desktop/InGameMenuToolSupport.cs'
    )
    RegisterHotKeyCopyFiles = @()
    # Only the legacy WPF window uses this API. That window is no longer maintained.
    RegisterHotKeyFiles = @(
        'StarBridge.Desktop/MainWindow.OverlayRuntime.cs'
    )
    # Exact source/destination pairs in open-core-manifest.json. Both names share
    # the same reviewed content and count; no directory prefix exemption.
    ExportedFiles = @{
        'StarBridge.OverlayRuntime.Windows/Rendering/GameCompatibleHotkeyListener.cs' = 'StarBridge.Desktop/GameCompatibleHotkeyListener.cs'
        'StarBridge.OverlayRuntime.Windows/Rendering/StarCitizenProcessProbe.cs' = 'StarBridge.Desktop/StarCitizenProcessProbe.cs'
    }
    Entries = @(
        @{
            File = 'StarBridge.Flutter/windows/runner/native_window_icon_mirror.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner_, WM_GETICON, kind, dpi)'
            Reason = 'Application-owned friends/chat/notice window icon mirror (WM_GETICON on our own main window); no input.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/native_holiday_calendar_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(popup, WM_GETICON, ICON_SMALL, 0)'
            Reason = 'Test-only icon messages on windows the test creates itself.'
            Count = 3
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/small_application_icon_cache.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(next))'
            Reason = 'Application-owned window large icon (taskbar) following the Windows light/dark theme; sets only our own HICON.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/taskbar_icon_theme_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, message, wparam, lparam)'
            Reason = 'Test-only helper: icon and theme messages to windows the test creates itself.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_loading_icons.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(next))'
            Reason = 'Application-owned loading-window icon (holiday variant); sets only our own HICON.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_window_icon_mirror.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window_, WM_SETICON, ICON_SMALL, 0)'
            Reason = 'Application-owned friends/chat/notice window icon mirror (WM_SETICON/WM_GETICON, own variant message); no input.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_window_icon_mirror.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window_, WM_SETICON, ICON_BIG, 0)'
            Reason = 'Application-owned friends/chat/notice window icon mirror (WM_SETICON/WM_GETICON, own variant message); no input.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_window_icon_mirror.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner_, WM_GETICON, kind, dpi))'
            Reason = 'Application-owned friends/chat/notice window icon mirror (WM_SETICON/WM_GETICON, own variant message); no input.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_window_icon_mirror.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window_, WM_SETICON, kind, reinterpret_cast<LPARAM>(next))'
            Reason = 'Application-owned friends/chat/notice window icon mirror (WM_SETICON/WM_GETICON, own variant message); no input.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_window_icon_mirror.h'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(self->window_, SmallIconVariantChangedMessage(), 0, 0)'
            Reason = 'Application-owned friends/chat/notice window icon mirror (WM_SETICON/WM_GETICON, own variant message); no input.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/native_holiday_calendar_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(first))'
            Reason = 'Test-only icon messages on windows the test creates itself.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/native_holiday_calendar_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(second))'
            Reason = 'Test-only icon messages on windows the test creates itself.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/native_holiday_calendar_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner, SmallIconVariantChangedMessage(), 0, 0)'
            Reason = 'Test-only icon messages on windows the test creates itself.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/native_holiday_calendar_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(popup, WM_GETICON, ICON_SMALL, 0) != before, "owner forwards variant to existing popup")'
            Reason = 'Test-only icon messages on windows the test creates itself.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/native_holiday_calendar_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(popup, WM_GETICON, ICON_SMALL, 0), "reset clears borrowed window slot")'
            Reason = 'Test-only icon messages on windows the test creates itself.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/menu_external_browser.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, WM_CLOSE, 0, 0)'
            Reason = 'Closes only the one default-browser --app window the menu started and identified (D346 A), on menu detach or when it is replaced; WM_CLOSE, never input.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsCommunityLogoPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero)'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsCommunityLogoPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam)'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsFirstUseLogPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(window, 0x0010, 0, 0)'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsFirstUseLogPicker.cs'
            Symbol = 'PostMessageW'
            Reference = '[DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "PostMessageW")]'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsFirstUseLogPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(nint window, uint message, nint wParam, nint lParam)'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsLegacyHangarFilePicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(window, 0x0010, 0, 0)'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsLegacyHangarFilePicker.cs'
            Symbol = 'PostMessageW'
            Reference = '[DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "PostMessageW")]'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.OverlayRuntime.Windows/WindowsLegacyHangarFilePicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(nint window, uint message, nint wParam, nint lParam)'
            Reason = 'Closes this process own file dialog (WM_CLOSE) when the request is cancelled; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/GameCompatibleHotkeyListener.cs'
            Symbol = 'PostThreadMessage'
            Reference = 'PostThreadMessage(listenerThreadId, WmQuit, UIntPtr.Zero, IntPtr.Zero)'
            Reason = 'Internal hotkey command dispatch and listener-thread shutdown; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/GameCompatibleHotkeyListener.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage( targetWindow, targetMessage, new UIntPtr(unchecked((uint)commandId)), IntPtr.Zero)'
            Reason = 'Internal hotkey command dispatch and listener-thread shutdown; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/GameCompatibleHotkeyListener.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage( IntPtr window, uint message, UIntPtr wParam, IntPtr lParam)'
            Reason = 'Internal hotkey command dispatch and listener-thread shutdown; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/GameCompatibleHotkeyListener.cs'
            Symbol = 'PostThreadMessage'
            Reference = 'PostThreadMessage( uint threadId, uint message, UIntPtr wParam, IntPtr lParam)'
            Reason = 'Internal hotkey command dispatch and listener-thread shutdown; includes P/Invoke declarations.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/InGameFleetModels.cs'
            Symbol = 'SendMessage'
            Reference = 'SendMessage'
            Reason = 'Chat action enum named SendMessage; not a Windows API.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/InGameFleetWindow.xaml.cs'
            Symbol = 'SendMessage'
            Reference = '? InGameFleetMemberAction.SendMessage'
            Reason = 'Chat action enum reference; not a Windows API.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/InGameFleetWindow.xaml.cs'
            Symbol = 'SendMessage'
            Reference = 'requestedAction == InGameFleetMemberAction.SendMessage &&'
            Reason = 'Chat action enum reference; not a Windows API.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/InGameMenuCoordinator.cs'
            Symbol = 'SendMessage'
            Reference = 'if (e.Action == InGameFleetMemberAction.SendMessage)'
            Reason = 'Chat action enum reference; not a Windows API.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/MainWindow.InGameMenu.cs'
            Symbol = 'SendMessage'
            Reference = 'if (e.Action != InGameFleetMemberAction.SendMessage ||'
            Reason = 'Chat action enum reference; not a Windows API.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/SmallApplicationIcons.cs'
            Symbol = 'SendMessage'
            Reference = 'SendMessage(_window, 0x0080, IntPtr.Zero, next.Handle)'
            Reason = 'Set or clear the application window icon; includes P/Invoke declaration.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/SmallApplicationIcons.cs'
            Symbol = 'SendMessage'
            Reference = 'SendMessage(_window, 0x0080, IntPtr.Zero, IntPtr.Zero)'
            Reason = 'Set or clear the application window icon; includes P/Invoke declaration.'
            Count = 1
        }
        @{
            File = 'StarBridge.Desktop/SmallApplicationIcons.cs'
            Symbol = 'SendMessage'
            Reference = 'SendMessage(IntPtr window, int message, IntPtr wparam, IntPtr lparam)'
            Reason = 'Set or clear the application window icon; includes P/Invoke declaration.'
            Count = 1
        }
        @{
            File = 'StarBridge.NativeHost/WindowsGameplayExportPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(dialog, 0x0010, 0, 0)'
            Reason = 'Cancel the client-owned save dialog with WM_CLOSE (0x0010); includes P/Invoke and EntryPoint.'
            Count = 1
        }
        @{
            File = 'StarBridge.NativeHost/WindowsGameplayExportPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(window, 0x0010, 0, 0)'
            Reason = 'Cancel the client-owned save dialog with WM_CLOSE (0x0010); includes P/Invoke and EntryPoint.'
            Count = 1
        }
        @{
            File = 'StarBridge.NativeHost/WindowsGameplayExportPicker.cs'
            Symbol = 'PostMessageW'
            Reference = '[DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "PostMessageW")]'
            Reason = 'Cancel the client-owned save dialog with WM_CLOSE (0x0010); includes P/Invoke and EntryPoint.'
            Count = 1
        }
        @{
            File = 'StarBridge.NativeHost/WindowsGameplayExportPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(nint window, uint message, nuint wParam, nint lParam)'
            Reason = 'Cancel the client-owned save dialog with WM_CLOSE (0x0010); includes P/Invoke and EntryPoint.'
            Count = 1
        }
        @{
            File = 'StarBridge.NativeHost/WindowsStorageFolderPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(handle, 0x10, 0, 0)'
            Reason = 'Cancel the client-owned folder picker with WM_CLOSE (0x10); includes P/Invoke and EntryPoint.'
            Count = 2
        }
        @{
            File = 'StarBridge.NativeHost/WindowsStorageFolderPicker.cs'
            Symbol = 'PostMessageW'
            Reference = '[DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "PostMessageW")]'
            Reason = 'Cancel the client-owned folder picker with WM_CLOSE (0x10); includes P/Invoke and EntryPoint.'
            Count = 1
        }
        @{
            File = 'StarBridge.NativeHost/WindowsStorageFolderPicker.cs'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(nint window, uint message, nint wParam, nint lParam)'
            Reason = 'Cancel the client-owned folder picker with WM_CLOSE (0x10); includes P/Invoke and EntryPoint.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/friends_window_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window_, kReclaim, static_cast<WPARAM>(epoch), 0)'
            Reason = 'D634 idle reclaim: posts a private message to the bridge''s own window so the engine is destroyed outside its method-response callback; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_holiday_alarm.h'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(self->window_, self->message_, 0, 0)'
            Reason = 'Holiday boundary timer wakes its own owner window once with a private WM_APP+3 message; no input to any other window or process.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_ERASEBKGND, reinterpret_cast<WPARAM>(erase_dc), 0)'
            Reason = 'D622 owned fixture window maximize, background erase and resize-state regression checks.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_ERASEBKGND, reinterpret_cast<WPARAM>(paint_dc), 0)'
            Reason = 'D622 owned fixture window maximize, background erase and resize-state regression checks.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_SYSCOMMAND, SC_MAXIMIZE, 0)'
            Reason = 'D622 owned fixture window maximize, background erase and resize-state regression checks.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCLBUTTONDBLCLK, HTCAPTION, 0)'
            Reason = 'D622 owned fixture window maximize, background erase and resize-state regression checks.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_SIZE, SIZE_RESTORED, size)'
            Reason = 'D622 owned fixture window maximize, background erase and resize-state regression checks.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCACTIVATE, TRUE, 0)'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_CLOSE, 0, 0)'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 9
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_TIMER, kRetiredTimeout, 0)'
            Reason = 'D725 repeated reclaim stress: fires only the owned fixture window retired-lease timer; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_TIMER, 0x5347, 0)'
            Reason = 'D634 retired lease regression: fires only the owned fixture window one-shot idle timer; verifies reclaim and cancellation, with no key/button delivery.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_TIMER, 0x5346, 0)'
            Reason = 'D611 empty-frame test: fires the owned test window ready timeout (kReadyTimeout); no key/button delivery.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCHITTEST, 0, point(80, 18))'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_SETCURSOR, reinterpret_cast<WPARAM>(window), MAKELPARAM(HTCAPTION, WM_MOUSEMOVE))'
            Reason = 'Owned test window caption cursor assertion (feedback 14); no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(GetWindow(window, GW_CHILD), WM_NCHITTEST, 0, point(80, 18))'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCHITTEST, 0, point(1, 1))'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCHITTEST, 0, MAKELPARAM(outer.right - MulDiv(22, dpi, 96), outer.top + MulDiv(18, dpi, 96)))'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCHITTEST, 0, point(80, 100))'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_NCHITTEST, 0, at)'
            Reason = 'Owned test window caption button-boundary hit-test (friends/notifications 88, messages 132 DIP); query only, no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/friends_window_bridge_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_GETMINMAXINFO, 0, reinterpret_cast<LPARAM>(&limits))'
            Reason = 'Owned test window activation, hit-test, sizing and close assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/installer_shutdown_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_CLOSE, 0, 0)'
            Reason = 'Owned test window close and installer end-session lifecycle assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/installer_shutdown_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_QUERYENDSESSION, 0, ENDSESSION_CLOSEAPP)'
            Reason = 'Owned test window close and installer end-session lifecycle assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/installer_shutdown_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_ENDSESSION, FALSE, ENDSESSION_CLOSEAPP)'
            Reason = 'Owned test window close and installer end-session lifecycle assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/installer_shutdown_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_ENDSESSION, TRUE, ENDSESSION_CLOSEAPP)'
            Reason = 'Owned test window close and installer end-session lifecycle assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_image_tools_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(pinned,WM_NCHITTEST,0,0)'
            Reason = 'Owned pinned-window hit-test and activation refusal assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_image_tools_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(pinned,WM_MOUSEACTIVATE,0,0)'
            Reason = 'Owned pinned-window hit-test and activation refusal assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(unrelated_target))'
            Reason = 'Synthetic fixture activation and timeout assertions; no keyboard or mouse input messages.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(focus_target, WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(unrelated_target))'
            Reason = 'Synthetic fixture activation and timeout assertions; no keyboard or mouse input messages.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(menu.handle(), WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(game_target))'
            Reason = 'Synthetic fixture activation and timeout assertions; no keyboard or mouse input messages.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(menu.handle(), WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(unrelated_target))'
            Reason = 'Synthetic fixture activation and timeout assertions; no keyboard or mouse input messages.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(menu.handle(), WM_TIMER, 0x534f, 0)'
            Reason = 'Synthetic fixture activation and timeout assertions; no keyboard or mouse input messages.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_focus_regression_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(menu.handle(), WM_ACTIVATE, WA_ACTIVE, 0)'
            Reason = 'Synthetic fixture activation and timeout assertions; no keyboard or mouse input messages.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_preview.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(label, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE)'
            Reason = 'Set fonts on preview-owned child controls.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_preview.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(button, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE)'
            Reason = 'Set fonts on preview-owned child controls.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_preview.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(status_label, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE)'
            Reason = 'Set fonts on preview-owned child controls.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_window_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(created, WM_ACTIVATE, WA_INACTIVE, 0)'
            Reason = 'Owned test window activation, frame timeout and close assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_window_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(created, WM_TIMER, 0x534d, 0)'
            Reason = 'Owned test window activation, frame timeout and close assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_window_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(created, WM_CLOSE, 0, 0)'
            Reason = 'Owned test window activation, frame timeout and close assertions.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_window_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(created, WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(companion))'
            Reason = 'Owned test windows: deactivation toward the companion small window (D346 A) keeps the menu, toward another window closes it.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/menu_overlay_window_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(created, WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(other))'
            Reason = 'Owned test windows: deactivation toward the companion small window (D346 A) keeps the menu, toward another window closes it.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/small_icon_dpi_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_GETICON, kind, dpi)'
            Reason = 'Owned test window icon queries and DPI-change assertion.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/small_icon_dpi_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_DPICHANGED, MAKELONG(192, 192), reinterpret_cast<LPARAM>(&rect))'
            Reason = 'Owned test window icon queries and DPI-change assertion.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/tray_surface_runtime_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner, WM_ACTIVATE, WA_INACTIVE, 0)'
            Reason = 'Owned fixture activation and private tray lifecycle/timeout notifications.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/tray_surface_runtime_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(panel, WM_CLOSE, 0, 0)'
            Reason = 'Owned fixture closes its own tray panel window (0.7.4 tray B step 2B FIX1 replaced the second-click close).'
            Count = 3
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/tray_surface_runtime_test.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(panel, WM_TIMER, 0x5343, 0)'
            Reason = 'Owned fixture activation and private tray lifecycle/timeout notifications.'
            Count = 3
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/tray_surface_runtime_test.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(panel, WM_APP + 0x71, 1, 0)'
            Reason = 'Owned fixture activation and private tray lifecycle/timeout notifications.'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/application_lifecycle_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window_, WM_CLOSE, 0, 0)'
            Reason = 'Close the application-owned window after every draft engine confirms persistence or the user explicitly chooses Quit anyway for this exit epoch.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(GetHandle(), SmallIconVariantChangedMessage(), 0, 0)'
            Reason = 'Application-owned window icon, close, and HTCAPTION title-bar drag from beginDrag.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'SendMessage'
            Reference = 'SendMessage(GetHandle(), WM_NCLBUTTONDOWN, HTCAPTION, 0)'
            Reason = 'Application-owned window icon, close, and HTCAPTION title-bar drag from beginDrag.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(GetHandle(), WM_CLOSE, 0, 0)'
            Reason = 'Application-owned window icon, close, and HTCAPTION title-bar drag from beginDrag.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(next))'
            Reason = 'Application-owned window icon, close, and HTCAPTION title-bar drag from beginDrag.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(GetHandle(), WM_SETICON, ICON_BIG, 0)'
            Reason = 'Application-owned window icon, close, and HTCAPTION title-bar drag from beginDrag.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/friends_window_bridge.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window_, WM_SETICON, ICON_SMALL, SendMessageW(owner_, WM_GETICON, ICON_SMALL, 0))'
            Reason = 'App social window icon and private first-frame/viewport notifications.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/friends_window_bridge.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(owner_, WM_GETICON, ICON_SMALL, 0)'
            Reason = 'App social window icon and private first-frame/viewport notifications.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/friends_window_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, kFrameReady, 0, 0)'
            Reason = 'App social window icon and private first-frame/viewport notifications.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/friends_window_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, kViewportChanged, 0, 0)'
            Reason = 'App social window icon and private first-frame/viewport notifications.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/application_lifecycle_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window_, WM_SYSCOMMAND, SC_MAXIMIZE, 0)'
            Reason = 'Own main window restores its remembered maximize after the first activation (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, kRequestLoadingFrame, 0, 0)'
            Reason = 'Own main window asks itself for a frame before the loading-window handoff (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/flutter_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(hwnd, kLoadingFrameReady, 0, 0)'
            Reason = 'Own main window marks its next raster frame ready for the handoff (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(dialog_, TDM_CLICK_BUTTON, IDOK, 0)'
            Reason = 'Loading window closes its own diagnostics TaskDialog before handoff or exit (0.7.4 loading window).'
            Count = 3
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window_, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(icon))'
            Reason = 'Loading window sets its own small icon (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(target, kHandoffReady, handoff_presentation_, 0)'
            Reason = 'Loading window tells the own main window that handoff can proceed (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, kRebuildTarget, 0, 0)'
            Reason = 'Loading window rebuilds its own Direct2D target after a failed paint or resize (0.7.4 loading window).'
            Count = 2
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, kDispatchActions, 0, 0)'
            Reason = 'Cross-thread action queue wakes the own loading window thread (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(target, message, 0, 0)'
            Reason = 'Loading window notifies the own main window of its private lifecycle messages (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/loading_window.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window_, kRebuildTarget, 0, 0)'
            Reason = 'Loading window rebuilds its own Direct2D target after restoring its fixed size (0.7.4 splash hardening).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(impl.handle(), WM_TIMER, kAnimationTimer, 0)'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_SYSCOMMAND, SC_MAXIMIZE, 0)'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_SIZE, SIZE_MAXIMIZED, MAKELPARAM(2560, 1392))'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_GETMINMAXINFO, 0, reinterpret_cast<LPARAM>(&limits))'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_SIZE, SIZE_MINIMIZED, 0)'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(hwnd, WM_SIZE, SIZE_RESTORED, MAKELPARAM(size.cx, size.cy))'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tests/loading_window_splash_test.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(impl.handle(), WM_PAINT, 0, 0)'
            Reason = 'Owned hidden loading-window fixture: maximize/size/paint/timer assertions; no key/button delivery.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/main.cpp'
            Symbol = 'SendMessageTimeoutW'
            Reference = 'SendMessageTimeoutW(splash, activate, 0, 0, SMTO_ABORTIFHUNG, 50, &handled)'
            Reason = 'Second launch activates the running instance through its own loading window class and private WM_APP+3 message (0.7.4 loading window).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/main.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(main, activate, 0, 0)'
            Reason = 'Second launch activates the running instance main window by its own class and private WM_APP+3 message (replaces the earlier existing-window form).'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/menu_overlay_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(hwnd, kFrameReady, static_cast<WPARAM>(generation), 0)'
            Reason = 'Private frame-ready notification to the owned overlay window.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/native_host_bridge.cpp'
            Symbol = 'PostMessage'
            Reference = 'PostMessage(window_, kPipeEventMessage, 0, reinterpret_cast<LPARAM>(raw))'
            Reason = 'Private pipe-event notification to the application-owned bridge window.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/tray_surface_bridge.cpp'
            Symbol = 'PostMessageW'
            Reference = 'PostMessageW(window, kFrameReady, static_cast<WPARAM>(token), 0)'
            Reason = 'Private frame-ready notification to the owned tray surface.'
            Count = 1
        }
        @{
            File = 'StarBridge.Flutter/windows/runner/win32_window.cpp'
            Symbol = 'SendMessageW'
            Reference = 'SendMessageW(window_handle_, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(taskbar_icon_))'
            Reason = 'Set the icon of the application-owned window.'
            Count = 1
        }
    )
}
