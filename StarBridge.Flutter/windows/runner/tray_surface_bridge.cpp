#include "tray_surface_bridge.h"
#include "frame_pressure_channel.h"
#include "manual_status_commands.h"
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <dwmapi.h>
#include <algorithm>
#include <atomic>
#include <optional>
#include <string>

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using Result = flutter::MethodResult<Value>;
using Channel = flutter::MethodChannel<Value>;
constexpr wchar_t kClass[] = L"StarBridge.Flutter.TraySurface.v1";
constexpr UINT kFrameReady = WM_APP + 0x71;
constexpr UINT_PTR kReadyTimeout = 0x5343;
constexpr UINT_PTR kFocusLossTimeout = 0x5344;
const Value* Field(const Map& map, const char* name) {
  const auto found = map.find(Value(name));
  return found == map.end() ? nullptr : &found->second;
}
}

class TraySurfaceBridge::Impl {
 public:
  Impl(HWND owner, flutter::BinaryMessenger* messenger, std::function<void()> open,
       std::function<void()> exit, std::function<void()> fallback,
       std::function<void(const TrayIconStatus&)> status)
      : owner_(owner), open_(std::move(open)), exit_(std::move(exit)),
        fallback_(std::move(fallback)), status_(std::move(status)),
        alive_(std::make_shared<std::atomic_bool>(true)),
        primary_(messenger, "starbridge/tray-primary", &flutter::StandardMethodCodec::GetInstance()) {
    primary_.SetMethodCallHandler([this](const auto& call, auto result) {
      if (call.method_name() == "configure") {
        const auto* map = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
        const auto* schema = map && Field(*map, "schemaVersion")
            ? std::get_if<int32_t>(Field(*map, "schemaVersion")) : nullptr;
        if (!schema || *schema != 1) {
          result->Error("tray.invalid_snapshot", "Invalid tray snapshot."); return;
        }
        snapshot_ = *map;
        const auto* target = Field(snapshot_, "trayLeftClick");
        const auto* name = target ? std::get_if<std::string>(target) : nullptr;
        left_click_ = name ? ParseTrayLeftClick(*name) : TrayLeftClick::kMainWindow;
        configured_ = true;
        PublishStatus();
        Update();
        result->Success();
      } else if (call.method_name() == "detach") {
        configured_ = false;
        left_click_ = TrayLeftClick::kMainWindow;
        snapshot_.clear(); PublishStatus(); Hide(); result->Success();
      } else { result->NotImplemented(); }
    });
    // FlutterWindow creates this bridge during native startup, before exposing
    // the main window. Keep both engines on their shared platform thread, but
    // pay the auxiliary engine's cold-start cost here, not on the first click
    // (or in an idle timer that would stall an already interactive main view).
    // No snapshot, refresh, account bootstrap or focus change is needed to
    // prepare the hidden view. Failure is retried by Show's normal fallback.
    Create();
  }
  ~Impl() {
    *alive_ = false;
    primary_.SetMethodCallHandler(nullptr);
    if (secondary_) secondary_->SetMethodCallHandler(nullptr);
    if (window_) {
      KillTimer(window_, kReadyTimeout);
      KillTimer(window_, kFocusLossTimeout);
    }
    secondary_.reset();
    frame_pressure_.reset();
    controller_.reset();
    if (window_) { SetWindowLongPtrW(window_, GWLP_USERDATA, 0); DestroyWindow(window_); }
  }
  bool Show(POINT anchor, bool keyboard, const RECT* icon, bool toggle) {
    if (!configured_) return false;
    if (wanted_) {
      if (toggle) Hide();
      return true;
    }
    // Recheck facts on opening as well as the shared background watch. This is
    // a state check: it does not activate the main window or replay open/close.
    primary_.InvokeMethod("refresh", nullptr);
    anchor_ = anchor; keyboard_ = keyboard; ++opening_; frame_ready_ = false;
    icon_ = icon ? std::optional<RECT>(*icon) : std::nullopt;
    if (!window_ && !Create()) return false;
    wanted_ = true;
    PublishCardOpen(true);
    Position();
    Update();
    SetTimer(window_, kReadyTimeout, 4000, nullptr);
    return true;
  }
  void Hide() {
    wanted_ = false;
    PublishCardOpen(false);
    deferred_focus_loss_ = {};
    if (window_) {
      KillTimer(window_, kReadyTimeout);
      KillTimer(window_, kFocusLossTimeout);
      ShowWindow(window_, SW_HIDE);
      EnableWindow(window_, FALSE);
    }
  }
  TrayLeftClick LeftClickTarget() const noexcept { return left_click_; }
  void ConfirmDoubleClick() {
    if (!deferred_focus_loss_.Pending()) return;
    deferred_focus_loss_.ConfirmDoubleClick();
    Reveal();
    // Explorer may still own the foreground during the press. In that case
    // let the swallowed release retry focus, or let the timer settle the blur
    // once the button is physically up if no tray release is delivered.
    if (GetForegroundWindow() == window_) FinishDeferredFocusLoss();
  }
  void KeepOpenAfterDoubleClick() {
    if (!deferred_focus_loss_.Pending()) return;
    Reveal();
    FinishDeferredFocusLoss();
  }
  void FinishDeferredFocusLoss() {
    if (!deferred_focus_loss_.Pending()) return;
    KillTimer(window_, kFocusLossTimeout);
    if (deferred_focus_loss_.Finish(GetForegroundWindow() == window_)) Hide();
  }
 private:
  void Deactivate() {
    if (!wanted_) return;
    POINT cursor{};
    // Explorer can take focus on the second press before it sends the tray
    // double-click callback. Let the click handler finish this gesture.
    std::optional<bool> over_icon;
    if (icon_ && GetCursorPos(&cursor)) {
      over_icon = PtInRect(&*icon_, cursor) != FALSE;
    }
    const bool already_pending = deferred_focus_loss_.Pending();
    const UINT timeout = GetDoubleClickTime();
    if (deferred_focus_loss_.Begin(left_click_,
                                  (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0,
                                  over_icon, GetTickCount64(), timeout) &&
        (already_pending || SetTimer(window_, kFocusLossTimeout, timeout,
                                    nullptr))) {
      return;
    }
    Hide();
  }
  bool Create() {
    WNDCLASSW wc{};
    wc.lpfnWndProc = WndProc; wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = kClass; wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    RegisterClassW(&wc); // Repeated registration is harmless in one process.
    window_ = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, kClass, L"SCM 星海舰桥",
        // Like the WPF quick panel, this is an independent tool window. An
        // owned popup can raise its owner when activated from the shell tray.
        // Flutter can request focus while MaterialApp is being initialized.
        // A disabled hidden parent prevents that request from activating it.
        WS_POPUP | WS_DISABLED, 0, 0, 336, 552, nullptr, nullptr, wc.hInstance, this);
    if (!window_) return false;
    const DWORD rounded = 2;
    DwmSetWindowAttribute(window_, 33, &rounded, sizeof(rounded));
    flutter::DartProject project(L"data");
    project.set_dart_entrypoint("trayMain");
    // Skia, like the main window, menu and social windows: engine run on
    // Impeller blocks this thread ~1.4 s (Release, 12-05) and the first tray
    // popup froze the main window; Skia takes ~30 ms.
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
    controller_ = std::make_unique<flutter::FlutterViewController>(336, 552, project);
    if (!controller_->engine() || !controller_->view()) {
      controller_.reset(); DestroyWindow(window_); window_ = nullptr; return false;
    }
    HWND child = controller_->view()->GetNativeWindow();
    SetParent(child, window_);
    SetWindowLongPtrW(child, GWL_STYLE, GetWindowLongPtrW(child, GWL_STYLE) | WS_CHILD);
    // SetParent does not lay out Flutter's initially off-screen child. Position
    // may keep the same 336x552 size, so no subsequent WM_SIZE is guaranteed.
    RECT client{};
    GetClientRect(window_, &client);
    MoveWindow(child, 0, 0, client.right, client.bottom, TRUE);
    ShowWindow(child, SW_SHOWNOACTIVATE);
    frame_pressure_ = std::make_unique<frame_pressure::Channel>(
        controller_->engine()->messenger());
    secondary_ = std::make_unique<Channel>(controller_->engine()->messenger(),
        "starbridge/tray-surface", &flutter::StandardMethodCodec::GetInstance());
    secondary_->SetMethodCallHandler([this](const auto& call, auto result) {
      if (call.method_name() == "ready") {
        dart_ready_ = true;
        // The main Dart binding may not exist during native startup yet. Do
        // not invent account/state defaults; configure will send real facts.
        if (configured_) result->Success(Value(Snapshot()));
        else result->Success();
      } else if (call.method_name() == "layout") {
        const auto* args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
        const auto* opening = args && Field(*args, "opening")
            ? std::get_if<int32_t>(Field(*args, "opening")) : nullptr;
        const auto* height = args && Field(*args, "height")
            ? std::get_if<int32_t>(Field(*args, "height")) : nullptr;
        if (!opening || !height || *height <= 0 || *height > 4096) {
          result->Error("tray.invalid_layout", "Invalid tray layout."); return;
        }
        if (configured_ && *opening == opening_ && content_height_ != *height) {
          content_height_ = *height;
          if (wanted_) Position();
        }
        result->Success();
      } else if (call.method_name() == "painted") {
        const auto* opening = call.arguments() ? std::get_if<int32_t>(call.arguments()) : nullptr;
        if (opening && *opening == opening_ && wanted_) {
          const auto life = alive_; const auto window = window_; const auto token = opening_;
          controller_->engine()->SetNextFrameCallback([life, window, token]() {
            if (*life) PostMessageW(window, kFrameReady, static_cast<WPARAM>(token), 0);
          });
          controller_->ForceRedraw();
        }
        result->Success();
      } else if (call.method_name() == "dismiss") {
        Hide(); result->Success();
      } else if (call.method_name() == "action") {
        const auto* args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
        const auto* command = args && Field(*args,"action") ? std::get_if<std::string>(Field(*args,"action")) : nullptr;
        if (!configured_ || !wanted_ || !command || busy_) {
          result->Error("tray.unavailable", "Tray action unavailable."); return;
        }
        if (*command == "open") { Hide(); result->Success(); open_(); return; }
        if (*command == "exit") { Hide(); result->Success(); exit_(); return; }
        const bool quiet_action = *command == "quietOn" ||
            *command == "quietOff" || *command == "quietSettings";
        if (!quiet_action && !IsTrayPrimaryAction(*command)) {
          result->Error("tray.invalid_action", "Unknown tray action."); return;
        }
        busy_ = true;
        // Quiet settings opens a dialog in the main window.
        if (*command == "quietSettings") {
          Hide();
          open_();
        }
        const auto life = alive_;
        const bool close_after = *command == "overlaySettings" ||
            *command == "openNow";
        auto pending = std::shared_ptr<Result>(std::move(result));
        primary_.InvokeMethod("action", std::make_unique<Value>(*args),
          std::make_unique<flutter::MethodResultFunctions<Value>>(
            [this, life, pending, close_after](const Value* value) {
              if (!*life) return;
              busy_ = false;
              if (close_after) { Hide(); open_(); }
              pending->Success(value ? *value : Value());
            },
            [this, life, pending](const std::string& code, const std::string&, const Value*) {
              if (!*life) return;
              busy_ = false; pending->Error(code, "Tray action failed.");
            },
            [this, life, pending]() {
              if (!*life) return;
              busy_ = false; pending->Error("tray.unavailable", "Tray action unavailable.");
            }));
      } else { result->NotImplemented(); }
    });
    return true;
  }
  Map Snapshot() const {
    auto value = snapshot_;
    value[Value("opening")] = Value(opening_);
    value[Value("keyboard")] = Value(keyboard_);
    return value;
  }
  void Update() {
    if (secondary_ && dart_ready_) secondary_->InvokeMethod("snapshot", std::make_unique<Value>(Snapshot()));
  }
  void Reveal() {
    if (!wanted_ || !configured_) return;
    KillTimer(window_, kReadyTimeout);
    EnableWindow(window_, TRUE);
    ShowWindow(window_, SW_SHOW); SetForegroundWindow(window_);
    if (controller_) SetFocus(controller_->view()->GetNativeWindow());
  }
  // 0.7.4 TODO 24 step 2: size for the monitor the panel opens on (not the
  // DPI the hidden window last had) and line it up with the notify icon.
  void Position() {
    const HMONITOR target = icon_
        ? MonitorFromRect(&*icon_, MONITOR_DEFAULTTONEAREST)
        : MonitorFromPoint(anchor_, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor{sizeof(monitor)};
    if (!GetMonitorInfoW(target, &monitor)) return;
    UINT dpi = FlutterDesktopGetDpiForMonitor(target);
    if (!dpi) dpi = GetDpiForWindow(window_);
    if (!dpi) dpi = 96;
    const SIZE size{MulDiv(336, dpi, 96), MulDiv(content_height_, dpi, 96)};
    const RECT place = TrayPanelRect(icon_ ? &*icon_ : nullptr, anchor_,
                                     monitor.rcWork, size);
    SetWindowPos(window_, HWND_TOPMOST, place.left, place.top,
                 place.right - place.left, place.bottom - place.top, SWP_NOACTIVATE);
  }
  void PublishStatus() {
    const auto* dot = Field(snapshot_, "trayDot");
    const auto* active = Field(snapshot_, "quietActive");
    const auto* tooltip = Field(snapshot_, "quietTooltip");
    const auto* dot_text = dot ? std::get_if<std::string>(dot) : nullptr;
    const auto* tooltip_text =
        tooltip ? std::get_if<std::string>(tooltip) : nullptr;
    auto next = ResolveTrayIconStatus(
        dot_text ? std::string_view(*dot_text) : std::string_view(),
        active ? std::get_if<bool>(active) : nullptr,
        tooltip_text ? std::string_view(*tooltip_text) : std::string_view());
    next.card_open = icon_status_.card_open;
    if (next == icon_status_) return;
    icon_status_ = std::move(next);
    if (status_) status_(icon_status_);
  }
  // The shell tooltip would cover the card and be clipped by it.
  void PublishCardOpen(bool open) {
    if (icon_status_.card_open == open) return;
    icon_status_.card_open = open;
    if (status_) status_(icon_status_);
  }
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<Impl*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<Impl*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (!self) return DefWindowProcW(window,message,wparam,lparam);
    if (message == WM_CLOSE) { self->Hide(); return 0; }
    if (message == WM_ACTIVATE) {
      if (LOWORD(wparam) == WA_INACTIVE) {
        self->Deactivate();
        return 0;
      }
      if (self->deferred_focus_loss_.Pending()) {
        KillTimer(window, kFocusLossTimeout);
        self->deferred_focus_loss_.Finish(/*active=*/true);
      }
    }
    if (message == WM_TIMER && wparam == kFocusLossTimeout) {
      if (self->deferred_focus_loss_.Due(
              GetTickCount64(), (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0)) {
        self->FinishDeferredFocusLoss();
      }
      return 0;
    }
    if (message == kFrameReady) {
      if (wparam == static_cast<WPARAM>(self->opening_)) {
        self->frame_ready_=true; if(self->dart_ready_) self->Reveal();
      }
      return 0;
    }
    if (message == WM_TIMER && wparam == kReadyTimeout) {
      // A killed timer message can already be queued. A dismissed/detached
      // surface must never resurrect itself through the system-menu fallback.
      if (self->wanted_ && self->configured_) {
        self->Hide(); self->fallback_();
      }
      return 0;
    }
    if (message == WM_DPICHANGED) {
      // Our placement wins over the suggested rectangle; the Flutter view
      // still has to learn the new scale, so pass the message on to it.
      if (self->wanted_) self->Position();
      if (self->controller_) {
        auto handled = self->controller_->HandleTopLevelWindowProc(
            window, message, wparam, lparam);
        if (handled) return *handled;
      }
      return 0;
    }
    if (message == WM_SIZE && self->controller_) {
      RECT rect{}; GetClientRect(window,&rect);
      MoveWindow(self->controller_->view()->GetNativeWindow(),0,0,rect.right,rect.bottom,TRUE);
    }
    if (self->controller_) {
      auto handled=self->controller_->HandleTopLevelWindowProc(window,message,wparam,lparam);
      if(handled) return *handled;
    }
    return DefWindowProcW(window,message,wparam,lparam);
  }
  HWND owner_, window_ = nullptr;
  POINT anchor_{};
  std::optional<RECT> icon_;
  TrayIconStatus icon_status_;
  TrayLeftClick left_click_ = TrayLeftClick::kMainWindow;
  TrayDeferredFocusLoss deferred_focus_loss_;
  bool configured_=false, wanted_=false, keyboard_=false, frame_ready_=false, dart_ready_=false, busy_=false;
  int opening_=0;
  int content_height_=552;
  Map snapshot_;
  std::function<void()> open_, exit_, fallback_;
  std::function<void(const TrayIconStatus&)> status_;
  std::shared_ptr<std::atomic_bool> alive_;
  Channel primary_;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<Channel> secondary_;
  std::unique_ptr<frame_pressure::Channel> frame_pressure_;
};

TraySurfaceBridge::TraySurfaceBridge(HWND owner, flutter::BinaryMessenger* messenger,
    std::function<void()> open, std::function<void()> exit, std::function<void()> fallback,
    std::function<void(const TrayIconStatus&)> status)
    : impl_(std::make_unique<Impl>(owner,messenger,std::move(open),std::move(exit),
                                   std::move(fallback),std::move(status))) {}
TraySurfaceBridge::~TraySurfaceBridge()=default;
bool TraySurfaceBridge::Show(POINT anchor, bool keyboard, const RECT* icon,
                             bool toggle) {
  return impl_->Show(anchor, keyboard, icon, toggle);
}
TrayLeftClick TraySurfaceBridge::LeftClickTarget() const noexcept {
  return impl_->LeftClickTarget();
}
void TraySurfaceBridge::ConfirmDoubleClick() {
  impl_->ConfirmDoubleClick();
}
void TraySurfaceBridge::KeepOpenAfterDoubleClick() {
  impl_->KeepOpenAfterDoubleClick();
}
void TraySurfaceBridge::FinishDeferredFocusLoss() {
  impl_->FinishDeferredFocusLoss();
}
void TraySurfaceBridge::Hide() { impl_->Hide(); }
