#include "silent_update_exit.h"
#include "application_lifecycle_bridge.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <shellapi.h>

#include <memory>
#include <string>

#include "resource.h"
#include "loading_window.h"
#include "loading_window_protocol.h"
#include "loading_handoff.h"
#include "tray_click_state.h"
#include "tray_icon_status.h"
#include "tray_surface_bridge.h"
#include "small_application_icon.h"
#include "taskbar_attention.h"
#include "draft_exit_confirmation.h"
#include "draft_exit_notice.h"
#include "launch_health.h"

namespace {

constexpr UINT kTrayCallbackMessage = WM_APP + 0x54;
constexpr UINT_PTR kStartupFallbackTimer = 0x5342;
constexpr UINT_PTR kStartupAttentionTimer = 0x5352;
constexpr UINT_PTR kDraftExitTimer = 0x5362;
constexpr UINT_PTR kSilentUpdateTimer = 0x5363;
constexpr UINT kStartupFallbackMilliseconds = 10000;
constexpr UINT kOpenCommand = 41001;
constexpr UINT kExitCommand = 41002;
constexpr UINT kTrayIconId = 1;
constexpr wchar_t kActivateInstanceMessage[] =
    L"StarBridge.Flutter.ActivateInstance.v1";

using MethodResult = flutter::MethodResult<flutter::EncodableValue>;

const bool* ReadBool(const flutter::EncodableMap& values,
                     const char* name) {
  const auto iterator = values.find(flutter::EncodableValue(name));
  return iterator == values.end()
             ? nullptr
             : std::get_if<bool>(&iterator->second);
}

bool ReadNotificationText(const flutter::EncodableMap& values, const char* name,
                          size_t capacity, std::wstring& text) {
  const auto it = values.find(flutter::EncodableValue(name));
  if (it == values.end()) return false;
  const auto* value = std::get_if<std::string>(&it->second);
  if (!value || value->empty() || value->size() > 1024 ||
      value->find('\0') != std::string::npos) return false;
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      value->data(), static_cast<int>(value->size()), nullptr, 0);
  if (size <= 0 || static_cast<size_t>(size) >= capacity) return false;
  text.resize(size);
  return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value->data(),
      static_cast<int>(value->size()), text.data(), size) == size;
}

}  // namespace

class ApplicationLifecycleBridge::Impl {
 public:
  Impl(HWND window,
       flutter::BinaryMessenger* messenger,
       bool startup_launch, loading_ui::Window* loading,
       bool wait_for_startup_preferences, bool restore_maximized,
       std::function<void()> redraw)
      : window_(window),
        loading_(loading),
        loading_waits_for_preferences_(wait_for_startup_preferences),
        restore_maximized_(restore_maximized),
        redraw_(std::move(redraw)),
        startup_launch_(startup_launch),
        taskbar_created_message_(RegisterWindowMessageW(L"TaskbarCreated")),
        activate_instance_message_(
            RegisterWindowMessageW(kActivateInstanceMessage)),
        channel_(std::make_unique<
                 flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "starbridge/application-lifecycle",
            &flutter::StandardMethodCodec::GetInstance())) {
    channel_->SetMethodCallHandler(
        [this](const auto& call, auto result) {
          HandleMethodCall(call, std::move(result));
        });
    tray_surface_ = std::make_unique<TraySurfaceBridge>(window_, messenger,
        [this]() { ShowMainWindow(/*user_request=*/true); }, [this]() { ExitApplication(); },
        [this]() { ShowSystemTrayMenu(); },
        [this](const TrayIconStatus& status) {
          tray_status_ = status;
          if (tray_icon_added_) RefreshTrayIcon();
        });
    attention_ = std::make_unique<TaskbarAttention>(window_);
    native_preparing_ = false;
    if (loading_) loading_->SetActionTarget(window_);
    if (deferred_show_) ShowMainWindow();
    if (handoff_pending_ && shell_frame_requested_ && redraw_) redraw_();
  }

  ~Impl() { Shutdown(); }

  void OnFirstFrameReady() {
    if (startup_resolved_ || allow_exit_ || NativeLoading()) {
      return;
    }
    if (startup_launch_ && !configured_) {
      SetTimer(window_, kStartupFallbackTimer, kStartupFallbackMilliseconds,
               nullptr);
      return;
    }
    startup_resolved_ = true;
    ShowMainWindow();
  }

  void OnLoadingHandoffFrame(bool timed_out = false) {
    if (!handoff_pending_ || (!timed_out && !shell_frame_requested_) ||
        allow_exit_ || shutting_down_) return;
    handoff_pending_ = false;
    KillTimer(window_, kLoadingHandoffTimer);
    if (!NativeLoading() || loading_->exit_requested()) return;
    if (timed_out) channel_->InvokeMethod("startupHandoffTimeout", nullptr);
    handoff_preparing_ = true;
    loading_->PrepareHandoff(window_);
  }

  bool RestoreMaximizedPending() const { return restore_maximized_; }

  void FinishLoadingHandoff(WPARAM presentation) {
    handoff_preparing_ = false;
    if (!NativeLoading() || allow_exit_ || loading_->exit_requested()) return;
    const bool minimized = (presentation & loading_ui::kHandoffMinimized) != 0;
    const bool foreground = (presentation & loading_ui::kHandoffForeground) != 0;
    loading_handed_off_ = true;
    startup_resolved_ = true;
    hidden_ = false;
    if (tray_surface_) tray_surface_->Hide();
    ClearDesktopNotification();
    if (open_request_.pending()) {
      // An explicit open (second launch / tray) during loading keeps the
      // existing foreground path; that process granted the foreground.
      ShowMainWindow();
      loading_->Dismiss();
      return;
    }
    restore_maximized_ = loading_handoff::Present(
        window_, loading_->handle(), minimized, foreground, restore_maximized_,
        [this]() { loading_->Dismiss(); });
    if (GetForegroundWindow() == window_ && !minimized) {
      if (!keep_running_in_background_) RemoveTrayIcon();
    } else {
      startup_flash_pending_ = true;
      if (attention_received_ ||
          !SetTimer(window_, kStartupAttentionTimer, 3000, nullptr)) {
        ResolveStartupFlash();
      }
    }
  }

  bool HandleCloseRequest() noexcept {
    if (allow_exit_ || !configured_ || shutting_down_) {
      return false;
    }
    if (!close_request_pending_) {
      close_request_pending_ = true;
      // Until Dart starts saving, this also covers an unresponsive primary.
      draft_saving_ = false;
      const auto epoch = keep_running_in_background_ ? 0 : draft_exit_.Begin();
      if (epoch && !SetTimer(window_, kDraftExitTimer, 3000, nullptr)) {
        if (draft_exit_.Timeout()) ShowDraftExitNotice(false);
      }
      const auto alive = alive_;
      auto received = [this, alive, epoch]() {
        if (*alive && epoch && !draft_saving_ && draft_exit_.epoch() == epoch) {
          VoidDraftExit();
          draft_notice_.Hide();
          KillTimer(window_, kDraftExitTimer);
        }
      };
      channel_->InvokeMethod(
          "closeRequested",
          std::make_unique<flutter::EncodableValue>(),
          std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
            [received](const flutter::EncodableValue*) { received(); },
            nullptr, nullptr));
    }
    return true;
  }

  bool HandleWindowMessage(UINT message,
                           WPARAM wparam,
                           LPARAM lparam) noexcept {
    if (message == WM_QUERYENDSESSION || message == WM_ENDSESSION) {
      launch_health::SessionMessage(message, wparam);
      session_ending_ = message == WM_QUERYENDSESSION || wparam != FALSE;
      if (session_ending_) silent_update_exit::Revoke();
    }
    if (message == WM_TIMER && wparam == kSilentUpdateTimer) {
      KillTimer(window_, kSilentUpdateTimer);
      if (silent_update_pending_ && draft_exit_.saved()) {
        silent_update_exit::Revoke(); ConfirmExit();
      }
      return true;
    }
    if (message == WM_TIMER && wparam == kDraftExitTimer) {
      KillTimer(window_, kDraftExitTimer);
      if (draft_exit_.Timeout()) ShowDraftExitNotice(false);
      return true;
    }
    if (loading_) {
      if (message == loading_ui::kHandoffReady) {
        if (handoff_preparing_) FinishLoadingHandoff(wparam);
        return true;
      }
      if (message == loading_ui::kRetryRequested) {
        if (NativeLoading()) channel_->InvokeMethod("startupRetryRequested", nullptr);
        return true;
      }
      if (message == loading_ui::kExitRequested) {
        if (loading_->exit_requested()) ExitApplication();
        return true;
      }
      if (message == loading_ui::kRenderingUnavailable) {
        handoff_preparing_ = false;
        loading_waits_for_preferences_ = false;
        if (!loading_handed_off_ && !allow_exit_) {
          channel_->InvokeMethod("startupNativeWindowUnavailable", nullptr);
          ShowMainWindow();
        }
        loading_->Cancel();
        return true;
      }
    }
    if (message == WM_SIZE && wparam == SIZE_MAXIMIZED) {
      restore_maximized_ = false;
    }
    if (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE) {
      // Recover if placement failed or the shell restored without using
      // SC_RESTORE. The normal background show is already maximized.
      if (restore_maximized_ && IsWindowVisible(window_) &&
          !IsIconic(window_) && !IsZoomed(window_))
        PostMessageW(window_, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
      CancelPendingStartupFlash();
      if (startup_flash_) {
        startup_flash_ = false;
        FlashStartup(FLASHW_STOP);
        if (attention_) {
          attention_->Set(attention_input_);
          attention_->SetSuspended(false);
        }
      }
    }
    if (message == WM_SYSCOMMAND && (wparam & 0xfff0) == SC_RESTORE &&
        restore_maximized_ && IsIconic(window_)) {
      restore_maximized_ = false;
      ShowWindow(window_, SW_SHOWMAXIMIZED);
      return true;
    }
    if (startup_flash_ && message == RegisterWindowMessageW(L"TaskbarButtonCreated"))
      FlashStartup(FLASHW_TRAY | FLASHW_TIMERNOFG);
    if (!startup_flash_ && attention_ && attention_->HandleMessage(message, wparam))
      return true;
    RefreshTrayApplicationIconForMessage(message, tray_icon_added_,
                                         [this] { RefreshTrayIcon(); });
    if (message == taskbar_created_message_) {
      tray_icon_added_ = false;
      tray_click_ = {};
      if (tray_surface_) tray_surface_->FinishDeferredFocusLoss();
      desktop_notification_active_ = false;
      if (keep_running_in_background_ || hidden_) {
        EnsureTrayIcon();
      }
      return true;
    }
    if (message == activate_instance_message_) {
      ShowMainWindow(/*user_request=*/true);
      return true;
    }
    if (message == WM_TIMER && wparam == kStartupFallbackTimer) {
      // Only one runner-owned timer exists. A delayed Host must never leave
      // the application invisible forever.
      KillTimer(window_, kStartupFallbackTimer);
      loading_waits_for_preferences_ = false;
      startup_resolved_ = true;
      ShowMainWindow();
      return true;
    }
    if (message == WM_TIMER && wparam == kLoadingHandoffTimer) {
      // A surface that cannot produce another raster must still be reachable.
      OnLoadingHandoffFrame(/*timed_out=*/true);
      return true;
    }
    if (message == WM_TIMER && wparam == kStartupAttentionTimer) {
      ResolveStartupFlash();
      return true;
    }
    if (message != kTrayCallbackMessage) {
      return false;
    }

    switch (static_cast<UINT>(lparam)) {
      case WM_LBUTTONDOWN:
        HandleTrayClick(TrayClickEvent::kLeftDown);
        break;
      case WM_LBUTTONUP:
        HandleTrayClick(TrayClickEvent::kLeftUp);
        break;
      case WM_LBUTTONDBLCLK:
        HandleTrayClick(TrayClickEvent::kLeftDoubleClick);
        break;
      case WM_RBUTTONUP:
        HandleTrayClick(TrayClickEvent::kRightUp);
        break;
      case WM_CONTEXTMENU:
        HandleTrayClick(TrayClickEvent::kMenu);
        break;
      case NIN_BALLOONUSERCLICK:
        ShowMainWindow(/*user_request=*/true);
        break;
    }
    return true;
  }

  void Shutdown() noexcept {
    if (shutting_down_) {
      return;
    }
    shutting_down_ = true;
    *alive_ = false;
    KillTimer(window_, kDraftExitTimer);
    if (loading_) {
      loading_->SetActionTarget(nullptr);
      loading_->Cancel();
    }
    if (startup_flash_) FlashStartup(FLASHW_STOP);
    CancelPendingStartupFlash();
    attention_.reset();
    tray_surface_.reset();
    KillTimer(window_, kStartupFallbackTimer);
    KillTimer(window_, kLoadingHandoffTimer);
    RemoveTrayIcon();
    if (channel_) {
      channel_->SetMethodCallHandler(nullptr);
      channel_.reset();
    }
  }

 private:
  static constexpr UINT_PTR kLoadingHandoffTimer = 0x5351;

  bool NativeLoading() const {
    return loading_ && !loading_handed_off_ && loading_->active();
  }

  void FlashStartup(DWORD flags) {
    FLASHWINFO info{sizeof(info), window_, flags, 0, 0};
    FlashWindowEx(&info);
  }

  void CancelPendingStartupFlash() {
    startup_flash_pending_ = false;
    KillTimer(window_, kStartupAttentionTimer);
  }

  void ResolveStartupFlash() {
    if (!startup_flash_pending_) return;
    CancelPendingStartupFlash();
    if (attention_input_.quiet || hidden_ || allow_exit_ || shutting_down_) return;
    startup_flash_ = true;
    if (attention_) attention_->SetSuspended(true);
    FlashStartup(FLASHW_TRAY | FLASHW_TIMERNOFG);
  }

  void RequestLoadingHandoff(bool shell_frame_requested) {
    if (handoff_preparing_) return;
    if (!handoff_pending_) {
      handoff_pending_ = true;
      if (!SetTimer(window_, kLoadingHandoffTimer, 3000, nullptr)) {
        OnLoadingHandoffFrame(/*timed_out=*/true);
        return;
      }
    }
    if (shell_frame_requested && !shell_frame_requested_) {
      shell_frame_requested_ = true;
      if (!native_preparing_ && redraw_) redraw_();
    }
  }

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<MethodResult> result) {
    const auto& method = call.method_name();
    if (method == "startupWindowState") {
      flutter::EncodableMap state;
      state[flutter::EncodableValue("active")] = flutter::EncodableValue(NativeLoading());
      if (loading_) {
        state[flutter::EncodableValue("elapsedMs")] =
            flutter::EncodableValue(loading_->elapsed_ms());
        if (const auto paint = loading_->first_paint_ms())
          state[flutter::EncodableValue("firstPaintMs")] = flutter::EncodableValue(*paint);
        if (NativeLoading())
          state[flutter::EncodableValue("language")] =
              flutter::EncodableValue(loading_protocol::LanguageName(loading_->language()));
      }
#ifdef STARBRIDGE_PRODUCT_VERSION
      // Diagnostics only; Dart keeps it only if it is a dotted version number.
      state[flutter::EncodableValue("clientVersion")] =
          flutter::EncodableValue(STARBRIDGE_PRODUCT_VERSION);
#endif
      if (NativeLoading()) {
        const auto folder = loading_ui::DataDirectory();
        if (!folder.empty()) {
          const int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
              folder.data(), static_cast<int>(folder.size()), nullptr, 0, nullptr, nullptr);
          if (bytes > 0) {
            std::string utf8(bytes, '\0');
            if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, folder.data(),
                static_cast<int>(folder.size()), utf8.data(), bytes, nullptr, nullptr) == bytes)
              state[flutter::EncodableValue("logFolder")] = flutter::EncodableValue(utf8);
          }
        }
      }
      result->Success(flutter::EncodableValue(state));
      return;
    }
    if (method == "startupProgress") {
      auto progress = loading_protocol::ParseProgress(call.arguments());
      if (!progress) {
        result->Error("startup.invalid_arguments", "Invalid startup progress");
        return;
      }
      if (NativeLoading()) {
        const bool complete = progress->phase == loading_ui::Phase::complete;
        const bool shell_frame_requested = progress->shell_frame_requested;
        loading_->Update(std::move(*progress));
        if (complete) RequestLoadingHandoff(shell_frame_requested);
      }
      result->Success();
      return;
    }
    if (method == "saveStartupWindowRecord") {
      const auto record = loading_protocol::ParseRecord(call.arguments());
      if (!record) {
        result->Error("startup.invalid_arguments", "Invalid startup preference record");
        return;
      }
      result->Success(flutter::EncodableValue(
          loading_record::Write(L"loading-window.txt", *record)));
      return;
    }
    if (method == "setTaskbarAttention") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      const bool* pending = args ? ReadBool(*args, "pending") : nullptr;
      const bool* reduce = args ? ReadBool(*args, "reduceMotion") : nullptr;
      // ChatFlash074 adds four fields; the two-field form (shutdown, older
      // callers) keeps the old meaning: everything flashes the main window.
      const bool* flash = args ? ReadBool(*args, "flashPending") : nullptr;
      const bool* messages = args ? ReadBool(*args, "messagesPending") : nullptr;
      const bool* quiet = args ? ReadBool(*args, "quiet") : nullptr;
      const std::string* mode = nullptr;
      if (args) {
        const auto field = args->find(flutter::EncodableValue("flashMode"));
        if (field != args->end()) mode = std::get_if<std::string>(&field->second);
      }
      const bool full = args && args->size() == 6 && flash && messages && quiet && mode &&
          (*mode == "always" || *mode == "minimized" || *mode == "never");
      if (!args || !pending || !reduce || !attention_ || !(args->size() == 2 || full)) {
        result->Error("attention.invalid_arguments", "Invalid taskbar state"); return;
      }
      TaskbarAttentionInput input;
      input.pending = *pending;
      input.reduce = *reduce;
      input.flash_pending = full ? *flash : *pending;
      input.messages_pending = full && *messages;
      input.quiet = full && *quiet;
      input.mode = !full || *mode == "always" ? ChatFlashMode::always
          : *mode == "minimized" ? ChatFlashMode::minimized : ChatFlashMode::never;
      attention_input_ = input;
      attention_received_ = true;
      ResolveStartupFlash();
      // Kept while the startup flash runs (suspended), applied when it ends.
      attention_->Set(input);
      if (input.quiet && startup_flash_) {
        startup_flash_ = false;
        FlashStartup(FLASHW_STOP);
        attention_->SetSuspended(false);
      }
      result->Success(); return;
    }
    if (method == "directMessageArrived") {
      // A direct message the user has not seen arrived; the native side
      // decides whether (and which window) to flash (ChatFlash074).
      if (call.arguments() && !call.arguments()->IsNull()) {
        result->Error("attention.invalid_arguments", "Unexpected arguments"); return;
      }
      // The chat window may flash even while the main window's startup flash
      // runs: it never touches the main window (R1 P2-1).
      if (attention_) attention_->MessageArrived();
      result->Success(); return;
    }
    if (method == "clearDesktopNotification") {
      ClearDesktopNotification();
      result->Success();
      return;
    }
    if (method == "showDesktopNotification") {
      const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
      std::wstring title, message;
      const bool* test = arguments ? ReadBool(*arguments, "test") : nullptr;
      if (!arguments || arguments->size() != 3 || !test ||
          !ReadNotificationText(*arguments, "title", 64, title) ||
          !ReadNotificationText(*arguments, "message", 256, message)) {
        result->Error("notification.invalid_arguments", "Invalid notification");
        return;
      }
      const auto now = GetTickCount64();
      if (shutting_down_ || (!*test && (GetForegroundWindow() == window_ ||
          (last_notification_tick_ != 0 && now - last_notification_tick_ < 10000)))) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      EnsureTrayIcon();
      NOTIFYICONDATAW data{};
      data.cbSize = sizeof(data);
      data.hWnd = window_;
      data.uID = kTrayIconId;
      // Do not queue stale notifications or play a second Windows sound.
      data.uFlags = NIF_INFO | NIF_REALTIME;
      data.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND | NIIF_RESPECT_QUIET_TIME;
      wcscpy_s(data.szInfoTitle, title.c_str());
      wcscpy_s(data.szInfo, message.c_str());
      const bool submitted = tray_icon_added_ && Shell_NotifyIconW(NIM_MODIFY, &data) == TRUE;
      desktop_notification_active_ = submitted;
      if (submitted) last_notification_tick_ = now;
      else if (!keep_running_in_background_ && !hidden_) RemoveTrayIcon();
      result->Success(flutter::EncodableValue(submitted));
      return;
    }
    if (method == "configure") {
      const auto* arguments =
          std::get_if<flutter::EncodableMap>(call.arguments());
      if (!arguments) {
        result->Error("lifecycle.invalid_arguments",
                      "configure requires a map");
        return;
      }
      const bool* keep_running =
          ReadBool(*arguments, "keepRunningInBackground");
      const bool* start_minimized = ReadBool(*arguments, "startMinimized");
      if (!keep_running || !start_minimized) {
        result->Error("lifecycle.invalid_arguments",
                      "application behavior is incomplete");
        return;
      }
      keep_running_in_background_ = *keep_running;
      start_minimized_ = *start_minimized;
      configured_ = true;
      KillTimer(window_, kStartupFallbackTimer);
      const bool start_in_tray =
          startup_launch_ && open_request_.StartInTray(start_minimized_);
      if (loading_waits_for_preferences_) {
        loading_waits_for_preferences_ = false;
        if (!start_in_tray && !allow_exit_) loading_->Show();
      }
      if (start_in_tray && !startup_resolved_) {
        if (NativeLoading()) {
          loading_->Dismiss();
          channel_->InvokeMethod("startupNativeWindowUnavailable", nullptr);
        }
        HideToTray(false);
      } else if (open_request_.pending() ||
                 (!startup_resolved_ && !NativeLoading())) {
        ShowMainWindow();
      }
      startup_resolved_ = true;
      if (keep_running_in_background_ || hidden_) {
        EnsureTrayIcon();
      } else {
        RemoveTrayIcon();
      }
      result->Success();
      return;
    }
    if (method == "hideToTray") {
      bool show_hint = false;
      bool quiet = false;
      if (const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments())) {
        if (const bool* value = ReadBool(*arguments, "showHint")) {
          show_hint = *value;
        }
        if (const bool* value = ReadBool(*arguments, "quiet")) {
          quiet = *value;
        }
      }
      HideToTray(show_hint, quiet);
      result->Success();
      return;
    }
    if (method == "cancelCloseRequest") {
      close_request_pending_ = false;
      // Failed-save notice retains its one-attempt explicit choice.
      if (draft_exit_.pending()) {
        VoidDraftExit();
        draft_notice_.Hide();
      }
      KillTimer(window_, kDraftExitTimer);
      result->Success();
      return;
    }
    if (method == "showAfterDraftFailure") {
      if (draft_exit_.Fail(DraftEpoch(call))) {
        KillTimer(window_, kDraftExitTimer);
        close_request_pending_ = false;
        ShowDraftExitNotice(true);
      }
      result->Success();
      return;
    }
    if (method == "allowsSilentUpdate") {
      result->Success(flutter::EncodableValue(!session_ending_ &&
          GetPropW(window_, L"StarBridge.SessionEnding") == nullptr));
      return;
    }
    if (method == "revokeSilentUpdate") {
      silent_update_exit::Revoke();
      result->Success();
      return;
    }
    if (method == "beginSilentUpdate") {
      result->Success(flutter::EncodableValue(draft_exit_.saved() && !session_ending_ &&
          GetPropW(window_, L"StarBridge.SessionEnding") == nullptr && silent_update_exit::Begin()));
      return;
    }
    if (method == "beginDraftExit") {
      if (!draft_exit_.pending()) {
        NotifyDraftExitVoided(draft_exit_.epoch());
        draft_notice_.Hide();
        draft_exit_.Begin();
        if (!SetTimer(window_, kDraftExitTimer, 3000, nullptr) && draft_exit_.Timeout()) {
          ShowDraftExitNotice(false);
        }
      }
      draft_saving_ = true;
      result->Success(flutter::EncodableValue(static_cast<int64_t>(draft_exit_.epoch())));
      return;
    }
    if (method == "completeDraftExit") {
      const bool saved = draft_exit_.Reply(DraftEpoch(call));
      if (saved) {
        KillTimer(window_, kDraftExitTimer);
        draft_notice_.Hide();
      }
      result->Success(flutter::EncodableValue(saved));
      return;
    }
    if (method == "draftEdited") {
      VoidDraftExit();
      draft_notice_.Hide();
      close_request_pending_ = false;
      KillTimer(window_, kDraftExitTimer);
      result->Success();
      return;
    }
    if (method == "exitApplication") {
      result->Success(flutter::EncodableValue(draft_exit_.saved()));
      if (draft_exit_.saved()) ConfirmExit();
      return;
    }
    result->NotImplemented();
  }

  void HideToTray(bool show_hint, bool quiet = false) {
    deferred_show_ = false;
    EnsureTrayIcon();
    hidden_ = true;
    close_request_pending_ = false;
    ShowWindow(window_, SW_HIDE);
    if (show_hint && !quiet) {
      NOTIFYICONDATAW data{};
      data.cbSize = sizeof(data);
      data.hWnd = window_;
      data.uID = kTrayIconId;
      data.uFlags = NIF_INFO;
      wcscpy_s(data.szInfoTitle, L"SCM 星海舰桥仍在运行");
      wcscpy_s(data.szInfo,
               L"应用已进入系统托盘。需要停止后台运行时，请选择“完全退出”。");
      data.dwInfoFlags = NIIF_INFO;
      Shell_NotifyIconW(NIM_MODIFY, &data);
    }
  }

  void ShowMainWindow(bool user_request = false) {
    if (allow_exit_ || shutting_down_ || (loading_ && loading_->exit_requested())) return;
    if (user_request) open_request_.Remember();
    if (loading_waits_for_preferences_ || handoff_preparing_) return;
    // Auxiliary Flutter construction can pump shared engine messages. Preserve
    // an early lifecycle request, but do not expose an interactive main window
    // while its tray engine is still doing synchronous startup work.
    if (native_preparing_) { deferred_show_ = true; return; }
    deferred_show_ = false;
    if (tray_surface_) tray_surface_->Hide();
    ClearDesktopNotification();
    open_request_.Take();
    if (NativeLoading()) { loading_->Activate(); return; }
    KillTimer(window_, kStartupFallbackTimer);
    hidden_ = false;
    close_request_pending_ = false;
    if (restore_maximized_) {
      restore_maximized_ = false;
      ShowWindow(window_, SW_SHOWMAXIMIZED);
    } else if (IsIconic(window_)) {
      ShowWindow(window_, SW_RESTORE);
    } else {
      ShowWindow(window_, SW_SHOW);
    }
    SetForegroundWindow(window_);
    if (!keep_running_in_background_) {
      RemoveTrayIcon();
    }
  }

  void EnsureTrayIcon() {
    if (tray_icon_added_) {
      return;
    }
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kTrayIconId;
    data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    data.uCallbackMessage = kTrayCallbackMessage;
    const auto next_icon = LoadTrayIcon();
    if (!next_icon) return;
    data.hIcon = next_icon;
    SetTrayTooltip(data);
    tray_icon_added_ = Shell_NotifyIconW(NIM_ADD, &data) == TRUE;
    if (tray_icon_added_) {
      if (tray_icon_) DestroyIcon(tray_icon_);
      tray_icon_ = next_icon;
    } else {
      DestroyIcon(next_icon);
    }
  }

  HICON LoadTrayIcon() const noexcept {
    const HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
    UINT dpi = taskbar ? GetDpiForWindow(taskbar) : GetDpiForSystem();
    if (dpi == 0) dpi = 96;
    const bool light_taskbar = SmallIconUsesDarkForeground();
    HICON base = LoadSmallApplicationIcon(
        GetSystemMetricsForDpi(SM_CXSMICON, dpi), light_taskbar);
    const HICON decorated = CreateTrayStatusIcon(
        base, tray_status_.dot, light_taskbar, tray_status_.quiet_active);
    if (!decorated) return base;
    DestroyIcon(base);
    return decorated;
  }

  void SetTrayTooltip(NOTIFYICONDATAW& data) const noexcept {
    const auto tooltip = TrayTooltipUtf8(tray_status_);
    if (tooltip.empty()) {
      data.szTip[0] = L'\0';
      return;
    }
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, tooltip.c_str(), -1,
                            data.szTip, ARRAYSIZE(data.szTip)) > 0) {
      return;
    }
    wcscpy_s(data.szTip, L"SCM 星海舰桥");
  }

  void RefreshTrayIcon() noexcept {
    const auto next_icon = LoadTrayIcon();
    if (!next_icon) return;
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kTrayIconId;
    data.uFlags = NIF_ICON | NIF_TIP;
    data.hIcon = next_icon;
    SetTrayTooltip(data);
    if (Shell_NotifyIconW(NIM_MODIFY, &data)) {
      if (tray_icon_) DestroyIcon(tray_icon_);
      tray_icon_ = next_icon;
    } else {
      DestroyIcon(next_icon);
    }
  }

  void ClearDesktopNotification() {
    if (!desktop_notification_active_) return;
    desktop_notification_active_ = false;
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kTrayIconId;
    data.uFlags = NIF_INFO;
    Shell_NotifyIconW(NIM_MODIFY, &data);
    if (!keep_running_in_background_ && !hidden_) RemoveTrayIcon();
  }

  void RemoveTrayIcon() {
    tray_click_ = {};
    if (tray_surface_) tray_surface_->FinishDeferredFocusLoss();
    if (!tray_icon_added_) {
      if (tray_icon_) DestroyIcon(tray_icon_);
      tray_icon_ = nullptr;
      return;
    }
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = kTrayIconId;
    Shell_NotifyIconW(NIM_DELETE, &data);
    tray_icon_added_ = false;
    desktop_notification_active_ = false;
    if (tray_icon_) DestroyIcon(tray_icon_);
    tray_icon_ = nullptr;
  }

  void HandleTrayClick(TrayClickEvent event) {
    const auto target = tray_surface_ ? tray_surface_->LeftClickTarget()
                                      : TrayLeftClick::kMainWindow;
    switch (tray_click_.Handle(event, target)) {
      case TrayClickAction::kMainWindow:
        ShowMainWindow(/*user_request=*/true);
        break;
      case TrayClickAction::kToggleQuickCard:
        ShowTrayMenu(/*toggle=*/true, /*keyboard_menu=*/false);
        if (tray_surface_) tray_surface_->FinishDeferredFocusLoss();
        break;
      case TrayClickAction::kShowQuickCard:
        if (tray_surface_) tray_surface_->FinishDeferredFocusLoss();
        ShowTrayMenu(/*toggle=*/false, event == TrayClickEvent::kMenu);
        break;
      case TrayClickAction::kNone:
        if (event == TrayClickEvent::kLeftUp && tray_surface_) {
          tray_surface_->KeepOpenAfterDoubleClick();
        } else if (event == TrayClickEvent::kLeftDoubleClick &&
                   target == TrayLeftClick::kQuickCard && tray_surface_) {
          tray_surface_->ConfirmDoubleClick();
        }
        break;
    }
  }

  void ShowTrayMenu(bool toggle, bool keyboard_menu) {
    POINT point{};
    if (!GetCursorPos(&point)) return;
    const bool keyboard = keyboard_menu || (GetKeyState(VK_APPS) & 0x8000) != 0 ||
        ((GetKeyState(VK_SHIFT) & 0x8000) != 0 && (GetKeyState(VK_F10) & 0x8000) != 0);
    // 0.7.4 TODO 24 step 2: open from the icon itself when the shell knows
    // where it is; otherwise the panel keeps the cursor rule.
    NOTIFYICONIDENTIFIER identifier{sizeof(identifier)};
    identifier.hWnd = window_;
    identifier.uID = kTrayIconId;
    RECT icon{};
    const bool located = tray_icon_added_ &&
        SUCCEEDED(Shell_NotifyIconGetRect(&identifier, &icon));
    if (tray_surface_ &&
        tray_surface_->Show(point, keyboard, located ? &icon : nullptr, toggle)) {
      return;
    }
    ShowSystemTrayMenu();
  }
  void ExitApplication() {
    const auto previous = draft_exit_.epoch();
    const auto epoch = draft_exit_.Begin();
    if (!epoch) return;
    NotifyDraftExitVoided(previous);
    draft_notice_.Hide();
    draft_saving_ = true;
    if (!SetTimer(window_, kDraftExitTimer, 3000, nullptr)) {
      if (draft_exit_.Timeout()) ShowDraftExitNotice(false);
    }
    const auto alive = alive_;
    auto reply = [this, alive, epoch](bool saved) {
      if (!*alive) return;
      if (saved ? !draft_exit_.Reply(epoch) : !draft_exit_.Fail(epoch)) return;
      KillTimer(window_, kDraftExitTimer);
      if (saved) {
        // Draft saving has its own three-second budget. The update stage starts
        // only after it is settled and has an independent Host/Dart deadline.
        silent_update_pending_ = true;
        if (!SetTimer(window_, kSilentUpdateTimer, 18000, nullptr)) {
          silent_update_exit::Revoke(); ConfirmExit(); return;
        }
        channel_->InvokeMethod("silentUpdateRequested", nullptr,
          std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
            [this, alive, epoch](const flutter::EncodableValue*) { if (*alive && draft_exit_.epoch() == epoch && draft_exit_.saved()) ConfirmExit(); },
            [this, alive, epoch](const std::string&, const std::string&, const flutter::EncodableValue*) { if (*alive && draft_exit_.epoch() == epoch && draft_exit_.saved()) ConfirmExit(); },
            [this, alive, epoch]() { if (*alive && draft_exit_.epoch() == epoch && draft_exit_.saved()) ConfirmExit(); }));
      }
      else { close_request_pending_ = false; ShowDraftExitNotice(true); }
    };
    channel_->InvokeMethod("fullExitRequested", nullptr,
      std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
        [reply](const flutter::EncodableValue* value) {
          const auto* saved = value ? std::get_if<bool>(value) : nullptr;
          reply(saved && *saved);
        },
        [reply](const std::string&, const std::string&,
                const flutter::EncodableValue*) { reply(false); },
        [reply]() { reply(false); }));
  }
  static uint64_t DraftEpoch(const flutter::MethodCall<flutter::EncodableValue>& call) {
    const auto* map = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    if (!map) return 0;
    const auto it = map->find(flutter::EncodableValue("epoch"));
    if (it == map->end()) return 0;
    if (const auto* n = std::get_if<int64_t>(&it->second)) return static_cast<uint64_t>(*n);
    if (const auto* n = std::get_if<int32_t>(&it->second)) return static_cast<uint64_t>(*n);
    return 0;
  }
  void ShowDraftExitNotice(bool failed) {
    ShowMainWindow(/*user_request=*/true);
    const int language = loading_ ? static_cast<int>(loading_->language()) : 2;
    draft_notice_.Show(window_, draft_exit_.epoch(), language, failed,
      [this](uint64_t epoch, bool force) {
        if (force) {
          if (draft_exit_.Force(epoch)) {
            NotifyDraftExitVoided(epoch);
            ConfirmExit();
          }
        } else if (epoch == draft_exit_.epoch()) {
          VoidDraftExit();
          close_request_pending_ = false;
          KillTimer(window_, kDraftExitTimer);
        }
      });
  }
  void NotifyDraftExitVoided(uint64_t epoch) {
    if (!channel_) return;
    flutter::EncodableMap args;
    args[flutter::EncodableValue("epoch")] =
        flutter::EncodableValue(static_cast<int64_t>(epoch));
    channel_->InvokeMethod("draftExitVoided",
        std::make_unique<flutter::EncodableValue>(args));
  }
  void VoidDraftExit() {
    silent_update_pending_ = false; KillTimer(window_, kSilentUpdateTimer);
    silent_update_exit::Revoke();
    const auto epoch = draft_exit_.epoch();
    draft_exit_.Cancel();
    NotifyDraftExitVoided(epoch);
  }
  void ConfirmExit() {
    silent_update_pending_ = false; KillTimer(window_, kSilentUpdateTimer);
    launch_health::NormalUserExit();
    draft_notice_.Hide();
    draft_exit_.Cancel();
    KillTimer(window_, kDraftExitTimer);
    allow_exit_ = true; close_request_pending_ = false;
    PostMessageW(window_, WM_CLOSE, 0, 0);
  }
  void ShowSystemTrayMenu() {
    POINT point{};
    if (!GetCursorPos(&point)) {
      return;
    }
    HMENU menu = CreatePopupMenu();
    if (!menu) {
      return;
    }
    AppendMenuW(menu, MF_STRING, kOpenCommand, L"打开星海舰桥");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kExitCommand, L"完全退出");
    if (NativeLoading()) loading_->Activate();
    else if (!loading_waits_for_preferences_) SetForegroundWindow(window_);
    const UINT command = TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0, window_,
        nullptr);
    DestroyMenu(menu);
    if (command == kOpenCommand) {
      ShowMainWindow(/*user_request=*/true);
    } else if (command == kExitCommand) {
      ExitApplication();
    }
  }

  HWND window_ = nullptr;
  bool session_ending_ = false;
  bool silent_update_pending_ = false;
  DraftExitConfirmation draft_exit_;
  DraftExitNotice draft_notice_;
  bool draft_saving_ = false;
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  loading_ui::Window* loading_ = nullptr;
  bool loading_waits_for_preferences_ = false;
  bool restore_maximized_ = false;
  std::function<void()> redraw_;
  bool loading_handed_off_ = false;
  bool handoff_pending_ = false;
  bool shell_frame_requested_ = false;
  bool handoff_preparing_ = false;
  loading_ui::StartupOpenRequest open_request_;
  bool startup_flash_ = false;
  bool startup_flash_pending_ = false;
  bool attention_received_ = false;
  TaskbarAttentionInput attention_input_;
  std::unique_ptr<TaskbarAttention> attention_;
  bool native_preparing_ = true;
  bool deferred_show_ = false;
  bool startup_launch_ = false;
  bool configured_ = false;
  bool startup_resolved_ = false;
  bool keep_running_in_background_ = false;
  bool start_minimized_ = false;
  bool hidden_ = false;
  bool close_request_pending_ = false;
  bool allow_exit_ = false;
  bool tray_icon_added_ = false;
  HICON tray_icon_ = nullptr;
  TrayIconStatus tray_status_;
  TrayClickState tray_click_;
  bool desktop_notification_active_ = false;
  ULONGLONG last_notification_tick_ = 0;
  bool shutting_down_ = false;
  UINT taskbar_created_message_ = 0;
  UINT activate_instance_message_ = 0;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<TraySurfaceBridge> tray_surface_;
};

ApplicationLifecycleBridge::ApplicationLifecycleBridge(
    HWND window,
    flutter::BinaryMessenger* messenger,
    bool startup_launch, loading_ui::Window* loading,
    bool wait_for_startup_preferences, bool restore_maximized,
    std::function<void()> redraw)
    : impl_(std::make_unique<Impl>(window, messenger, startup_launch, loading,
                                  wait_for_startup_preferences, restore_maximized,
                                  std::move(redraw))) {}

ApplicationLifecycleBridge::~ApplicationLifecycleBridge() = default;

void ApplicationLifecycleBridge::OnFirstFrameReady() {
  impl_->OnFirstFrameReady();
}

void ApplicationLifecycleBridge::OnLoadingHandoffFrame() {
  impl_->OnLoadingHandoffFrame();
}

bool ApplicationLifecycleBridge::RestoreMaximizedPending() const {
  return impl_->RestoreMaximizedPending();
}

bool ApplicationLifecycleBridge::HandleCloseRequest() noexcept {
  return impl_->HandleCloseRequest();
}

bool ApplicationLifecycleBridge::HandleWindowMessage(
    UINT message,
    WPARAM wparam,
    LPARAM lparam) noexcept {
  return impl_->HandleWindowMessage(message, wparam, lparam);
}

void ApplicationLifecycleBridge::Shutdown() noexcept { impl_->Shutdown(); }
