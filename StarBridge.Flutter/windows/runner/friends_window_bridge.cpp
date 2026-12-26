#include "friends_window_bridge.h"
#include "window_open_diagnostics.h"
#include "native_window_icon_mirror.h"
#include "draft_exit_confirmation.h"
#include "window_hidden_draft_rpc.h"
#include "frame_pressure_channel.h"
#include "taskbar_attention.h"
#include "social_read_admission.h"
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <dwmapi.h>
#include <windowsx.h>
#include <algorithm>
#include <atomic>
#include <chrono>

#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_COLOR_NONE
#define DWMWA_COLOR_NONE 0xFFFFFFFE
#endif

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using Channel = flutter::MethodChannel<Value>;
using Result = flutter::MethodResult<Value>;
#ifdef STARBRIDGE_FRIENDS_TEST
constexpr wchar_t kClass[] = L"StarBridge.Flutter.Friends.Fixture";
#else
constexpr wchar_t kClass[] = L"StarBridge.Flutter.Friends.v1";
#endif
constexpr wchar_t kChildOwner[] = L"StarBridge.Friends.ChromeOwner";
constexpr UINT kFrameReady = WM_APP + 0x73;
constexpr UINT kViewportChanged = WM_APP + 0x74;
constexpr UINT_PTR kReadyTimeout = 0x5346;
constexpr UINT_PTR kRetiredTimeout = 0x5347;
// D725：与 Dart 端 WindowIdleReclaim.hiddenLifetime 一致
constexpr UINT kRetiredTimeoutMilliseconds = 60000;
const Value* Field(const Map& map, const char* name) {
  const auto it = map.find(Value(name));
  return it == map.end() ? nullptr : &it->second;
}
int Number(const Map& map, const char* name) {
  const auto* value = Field(map, name);
  const auto* number = value ? std::get_if<int32_t>(value) : nullptr;
  return number ? *number : -1;
}
int64_t Integer64(const Map& map, const char* name) {
  const auto* value = Field(map, name);
  if (const auto* value32 = value ? std::get_if<int32_t>(value) : nullptr) return *value32;
  const auto* value64 = value ? std::get_if<int64_t>(value) : nullptr;
  return value64 ? *value64 : -1;
}
// A chat window title from the chat engine: valid UTF-8, 1..200 UTF-16 units,
// no control characters. Anything else is refused (empty result).
std::wstring WideTitle(const std::string& text) {
  if (text.empty() || text.size() > 800) return {};
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
      static_cast<int>(text.size()), nullptr, 0);
  if (length <= 0 || length > 200) return {};
  std::wstring wide(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
      static_cast<int>(text.size()), wide.data(), length);
  for (const wchar_t c : wide) if (c < 0x20 || c == 0x7f) return {};
  return wide;
}
int64_t WallMicros() {
  return std::chrono::duration_cast<std::chrono::microseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count();
}
bool HealthEnvelope(const Map& map) {
  const auto* scope_value = Field(map, "scope");
  const auto* scope = scope_value ? std::get_if<std::string>(scope_value) : nullptr;
  const auto* healthy = Field(map, "healthy");
  return map.size() == 6 && scope && !scope->empty() && scope->size() <= 128 &&
      healthy && std::get_if<bool>(healthy) && Number(map, "opening") > 0 &&
      Number(map, "revision") >= 0 && Number(map, "leaseMilliseconds") == 3000 &&
      Integer64(map, "sentAtUtcMilliseconds") > 0;
}
struct OpeningFrame {
  uint32_t background, border, caption, caption_line, title_color;
  std::wstring title;
  bool Read(const Map& snapshot) {
    const auto* value = Field(snapshot, "frame");
    const auto* map = value ? std::get_if<Map>(value) : nullptr;
    if (!map) return false;
    const char* keys[] = {"background", "border", "caption", "captionLine", "titleColor"};
    uint32_t* colors[] = {&background, &border, &caption, &caption_line, &title_color};
    for (size_t i = 0; i < 5; ++i) {
      const auto color = Integer64(*map, keys[i]);
      if (color < 0 || color > UINT32_MAX) return false;
      *colors[i] = static_cast<uint32_t>(color);
    }
    const auto* text_value = Field(*map, "title");
    const auto* text = text_value ? std::get_if<std::string>(text_value) : nullptr;
    title = text ? WideTitle(*text) : std::wstring();
    return !title.empty();
  }
  static COLORREF Color(uint32_t argb, uint32_t under) {
    const auto a = argb >> 24;
    auto blend = [&](int shift) {
      return (((argb >> shift) & 255) * a + ((under >> shift) & 255) * (255 - a) + 127) / 255;
    };
    return RGB(blend(16), blend(8), blend(0));
  }
  void Paint(HWND window, HDC dc) const {
    RECT rect{}; GetClientRect(window, &rect);
    UINT dpi = GetDpiForWindow(window); if (!dpi) dpi = 96;
    auto fill = [&](RECT area, uint32_t color, uint32_t under) {
      const HBRUSH brush = CreateSolidBrush(Color(color, under));
      FillRect(dc, &area, brush); DeleteObject(brush);
    };
    fill(rect, background, background);
    RECT band = rect; band.bottom = std::min(rect.bottom, static_cast<LONG>(MulDiv(34, dpi, 96)));
    fill(band, caption, background);
    RECT line = band; line.top = std::max(0L, line.bottom - MulDiv(1, dpi, 96));
    fill(line, caption_line, caption);
    const LONG edge = std::max(1, MulDiv(1, dpi, 96));
    fill(RECT{0, 0, rect.right, edge}, border, caption);
    fill(RECT{0, rect.bottom - edge, rect.right, rect.bottom}, border, background);
    fill(RECT{0, edge, edge, band.bottom}, border, caption);
    fill(RECT{rect.right - edge, edge, rect.right, band.bottom}, border, caption);
    fill(RECT{0, band.bottom, edge, rect.bottom - edge}, border, background);
    fill(RECT{rect.right - edge, band.bottom, rect.right, rect.bottom - edge}, border, background);
    // No title text: the windows draw theirs in the bundled style fonts
    // (Source Sans 3 / Source Han Sans / Saira), which GDI cannot match, so a
    // native title would visibly change font when the content covers it.
    // title/titleColor stay validated for a later font-matched pass.
  }
};
}

class FriendsWindowBridge::Impl {
 public:
  Impl(HWND owner, flutter::BinaryMessenger* messenger, std::wstring data_path, std::string kind)
      : owner_(owner), data_path_(std::move(data_path)), kind_(std::move(kind)), alive_(std::make_shared<std::atomic_bool>(true)),
        primary_(messenger, "starbridge/" + kind_ + "-primary", &flutter::StandardMethodCodec::GetInstance()) {
    primary_.SetMethodCallHandler([this](const auto& call, auto result) {
      if (call.method_name() == "diagnose") {
        auto state = window_open_diagnostics::Read(window_, owner_);
        state[Value("mainActive")] = Value(main_active_at_show_);
        state[Value("sinceStartMs")] = Value(window_open_diagnostics::SinceStartMs());
        state[Value("nativeShown")] = Value(native_shown_);
        result->Success(Value(state)); return;
      }
#ifdef STARBRIDGE_FRIENDS_TEST
      if (call.method_name() == "fixtureNoActivate") {
        fixture_no_activate_ = true;
        result->Success(); return;
      }
      if (call.method_name() == "fixtureStatus") {
        result->Success(Value(Map{{Value("dartReady"), Value(dart_ready_)},
          {Value("engineAlive"), Value(controller_ != nullptr)},
          {Value("frameBeforeEngine"), Value(frame_before_engine_)}})); return;
      }
      if (call.method_name() == "fixturePainted") {
        frame_ready_ = true; dart_ready_ = true;
        painted_opening_ = Number(snapshot_, "opening"); Reveal();
        result->Success(); return;
      }
#endif
      if (call.method_name() == "prepare") {
        CancelRetiredTimer();
        ++reclaim_epoch_;
        // Idle warm-up (D561): build the hidden window and engine ahead of the
        // first click. Never shows, activates or sends a snapshot; Reveal still
        // waits for an explicit show and its painted opening.
        result->Success(Value((window_ || Create()) && (controller_ || CreateEngine()))); return;
      }
      if (call.method_name() == "detach") {
        CancelRetiredTimer();
        ++reclaim_epoch_; retained_state_.clear();
        lease_retired_ = true;
        Hide(); snapshot_.clear(); has_content_ = false;
        // A retired primary lease must never expose its retained pixels to a
        // later account/shell. Ordinary WM_CLOSE still reuses painted content.
        if (controller_) ShowWindow(controller_->view()->GetNativeWindow(), SW_HIDE);
        if (window_) retired_timer_ = SetTimer(window_, kRetiredTimeout, kRetiredTimeoutMilliseconds, nullptr) != 0;
        result->Success(); return;
      }
      if (call.method_name() == "reclaim") {
        Reclaim(std::move(result)); return;
      }
      if (call.method_name() == "flushDrafts" && kind_ == "messages") {
        if (!secondary_) { result->Success(Value(true)); return; }
        secondary_->InvokeMethod("flushDrafts", nullptr, std::move(result));
        return;
      }
      if (call.method_name() == "activityHealth" && kind_ == "messages") {
        const auto* map = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
        if (!map || !HealthEnvelope(*map)) {
          result->Error("friends.invalid_activity_health", "Invalid activity health envelope."); return;
        }
        const auto* current_scope_value = Field(snapshot_, "activityScope");
        const auto* current_scope = current_scope_value ? std::get_if<std::string>(current_scope_value) : nullptr;
        const auto* scope = std::get_if<std::string>(Field(*map, "scope"));
        const auto now = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
        const auto sent = Integer64(*map, "sentAtUtcMilliseconds");
        if (!wanted_ || !dart_ready_ || !secondary_ || !current_scope || *current_scope != *scope ||
            Number(*map, "opening") != Number(snapshot_, "opening") || sent > now || now - sent >= 3000) {
          result->Success(Value(false)); return;
        }
        // A bounded scheduling hint only: never replace the content snapshot,
        // acknowledge paint, create, reveal, focus, or call the Host.
        secondary_->InvokeMethod("activityHealth", std::make_unique<Value>(*map));
        result->Success(Value(true)); return;
      }
      if (call.method_name() != "show" && call.method_name() != "snapshot") {
        result->NotImplemented(); return;
      }
      const auto* map = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
      const auto* view = map && Field(*map, "view") ? std::get_if<std::string>(Field(*map, "view")) : nullptr;
      if (!map || !view || view->size() > 1048576 || Number(*map, "opening") < 1 ||
          Number(*map, "revision") < 0) {
        result->Error("friends.invalid_snapshot", "Invalid friends snapshot."); return;
      }
      if (call.method_name() == "show") {
        main_active_at_show_ = GetForegroundWindow() == owner_ &&
            GetActiveWindow() == owner_;
        native_shown_ = false;
        CancelRetiredTimer();
        lease_retired_ = false;
        ++reclaim_epoch_;
        const bool reopening = !wanted_;
        snapshot_ = *map;
        if (!retained_state_.empty()) snapshot_[Value("retainedState")] = Value(retained_state_);
        frame_valid_ = opening_frame_.Read(snapshot_);
        if (frame_valid_) { surface_colour_ = opening_frame_.background; surface_known_ = true; }
        const auto created_from = WallMicros();
        const bool needs_engine = !controller_;
        if (!window_) {
          // Loading diagnostics (2026-10-21): window + engine creation span,
          // wall clock, so the primary trace can place it beside the click.
          if (!Create()) { result->Success(Value(false)); return; }
        }
        if (reopening) painted_opening_ = -1;
        if (show_result_) show_result_->Success(Value(false));
        show_result_ = std::move(result);
        awaiting_paint_ = true;
        wanted_ = true;
        SetTimer(window_, kReadyTimeout, 8000, nullptr);
        // Show and synchronously paint before the potentially slow engine
        // constructor. No animation, polling or repeated invalidation.
        if (frame_valid_) {
          native_frame_ = !has_content_;
          if (controller_) ShowWindow(controller_->view()->GetNativeWindow(), native_frame_ ? SW_HIDE : SW_SHOWNOACTIVATE);
          ShowTopLevel();
          if (native_frame_) RedrawWindow(window_, nullptr, nullptr, RDW_INVALIDATE | RDW_UPDATENOW);
          CompleteShow();
        }
        if (needs_engine) {
          if (!CreateEngine()) { FailOpening(); return; }
          primary_.InvokeMethod("engineCreated", std::make_unique<Value>(Map{
              {Value("opening"), Value(Number(snapshot_, "opening"))},
              {Value("beginWallUs"), Value(created_from)},
              {Value("endWallUs"), Value(WallMicros())}}));
        }
        Update();
        // Reopening after detach: the hidden child may not schedule a frame
        // by itself, and Reveal waits for this opening's painted.
        if (!needs_engine && reopening && native_frame_) controller_->ForceRedraw();
        Reveal();
      } else {
        if (Number(*map, "opening") == Number(snapshot_, "opening") &&
            Number(*map, "revision") >= Number(snapshot_, "revision")) {
          snapshot_ = *map; Update();
          // A theme change arrives as a snapshot: keep the erase colour current.
          OpeningFrame latest{};
          if (latest.Read(snapshot_)) { surface_colour_ = latest.background; surface_known_ = true; }
        }
        result->Success();
      }
    });
  }
  ~Impl() {
    primary_.SetMethodCallHandler(nullptr);
    DestroyEngineWindow();
  }
 private:
  void CancelRetiredTimer() {
    if (window_) KillTimer(window_, kRetiredTimeout);
    retired_timer_ = false;
  }
  bool Reclaimable() const {
    return window_ && !wanted_ && !IsWindowVisible(window_) && !IsIconic(window_);
  }
  void Reclaim(std::unique_ptr<Result> result) {
    if (!Reclaimable() || !dart_ready_ || !secondary_ || pending_reclaim_ || pending_capture_) {
      result->Success(Value(false)); return;
    }
    const auto epoch = reclaim_epoch_; const auto alive = alive_;
    auto completion = std::shared_ptr<Result>(std::move(result));
    const auto saving = reclaim_drafts_.Begin();
    pending_capture_ = completion;
    if (!SetTimer(window_, kDraftReclaimTimeout, 3000, nullptr)) {
      reclaim_drafts_.Cancel(); pending_capture_.reset();
      completion->Success(Value(false)); return;
    }
    auto refused = [this, alive, saving, completion]() {
      if (!*alive || !reclaim_drafts_.Fail(saving)) return;
      KillTimer(window_, kDraftReclaimTimeout); pending_capture_.reset();
      completion->Success(Value(false));
    };
    secondary_->InvokeMethod("captureIdleState", nullptr,
        std::make_unique<flutter::MethodResultFunctions<Value>>(
          [this, alive, epoch, saving, completion](const Value* value) {
            if (!*alive || !reclaim_drafts_.Reply(saving)) return;
            KillTimer(window_, kDraftReclaimTimeout); pending_capture_.reset();
            const auto* map = value ? std::get_if<Map>(value) : nullptr;
            const auto* allowed = map ? Field(*map, "canReclaim") : nullptr;
            const auto* state = map ? Field(*map, "state") : nullptr;
            if (epoch != reclaim_epoch_ || !Reclaimable() || !allowed ||
                !std::get_if<bool>(allowed) || !std::get<bool>(*allowed) ||
                !state || !std::get_if<Map>(state)) {
              completion->Success(Value(false)); return;
            }
            candidate_state_ = lease_retired_ ? Map{} : std::get<Map>(*state);
            // Do not destroy the engine inside its message response callback.
            pending_reclaim_ = completion;
            if (!PostMessageW(window_, kReclaim, static_cast<WPARAM>(epoch), 0)) {
              candidate_state_.clear(); pending_reclaim_.reset();
              completion->Success(Value(false));
            }
          },
          [refused](const std::string&, const std::string&, const Value*) { refused(); },
          [refused]() { refused(); }));
  }
  void DestroyEngineWindow() {
    reclaim_drafts_.Cancel();
    if (window_) KillTimer(window_, kDraftReclaimTimeout);
    if (pending_capture_) { pending_capture_->Success(Value(false)); pending_capture_.reset(); }
    CancelRetiredTimer();
    candidate_state_.clear();
    *alive_ = false;
    if (show_result_) { show_result_->Success(Value(false)); show_result_.reset(); }
    if (pending_reclaim_) { pending_reclaim_->Success(Value(false)); pending_reclaim_.reset(); }
    if (window_) KillTimer(window_, kReadyTimeout);
    if (secondary_) secondary_->SetMethodCallHandler(nullptr);
    if (controller_ && controller_->view() && child_proc_) {
      const HWND child = controller_->view()->GetNativeWindow();
      SetWindowLongPtrW(child, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(child_proc_));
      RemovePropW(child, kChildOwner);
    }
    secondary_.reset(); frame_pressure_.reset(); controller_.reset();
    icon_mirror_.Reset();
    if (window_) {
      if (kind_ == "messages") TaskbarAttention::SetChatWindow(nullptr);
      SetWindowLongPtrW(window_, GWLP_USERDATA, 0); DestroyWindow(window_);
    }
    window_ = nullptr; child_proc_ = nullptr;
    wanted_ = dart_ready_ = frame_ready_ = has_content_ = awaiting_paint_ = native_frame_ = false;
    painted_opening_ = sent_zoomed_ = sent_opening_ = -1; sent_active_ = false;
    alive_ = std::make_shared<std::atomic_bool>(true);
  }
  bool Maximizable() const { return kind_ == "messages"; }
  bool Create() {
    WNDCLASSEXW cls{sizeof(cls)};
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpfnWndProc = WndProc; cls.lpszClassName = kClass;
    cls.hCursor = LoadCursor(nullptr, IDC_ARROW);
    // No class brush: WM_ERASEBKGND paints the surface colour, so an edge
    // drag never flashes black before Flutter's next frame.
    cls.hbrBackground = nullptr;
    RegisterClassExW(&cls);
    // Unowned and not topmost: minimizing the main window or changing focus
    // must not hide friends. WM_CLOSE hides; primary shutdown destroys.
    const wchar_t* title = kind_ == "messages" ? L"聊天 · SCM 星海舰桥" : kind_ == "notifications" ? L"通知 · SCM 星海舰桥" : L"好友 · SCM 星海舰桥";
    // 12-03 plan: friends and notifications open at their minimum width, in
    // DIP like WM_GETMINMAXINFO (raw pixels fell below it above 100 % scale).
    const UINT create_dpi = owner_ ? GetDpiForWindow(owner_) : GetDpiForSystem();
    // Chat keeps its earlier 920 px opening size.
    const int width = kind_ == "messages"
        ? 920
        : MulDiv(kind_ == "notifications" ? 340 : 300, create_dpi, 96);
    // D622: friends and notifications are ordinary windows that minimize but
    // never maximize; only chat keeps the maximize box.
    window_ = CreateWindowExW(WS_EX_APPWINDOW, kClass, title,
        WS_POPUP | WS_THICKFRAME | WS_MINIMIZEBOX | WS_SYSMENU | WS_DISABLED |
            (Maximizable() ? WS_MAXIMIZEBOX : 0),
        CW_USEDEFAULT, CW_USEDEFAULT, width, 700,
        nullptr, nullptr, cls.hInstance, this);
    if (!window_) return false;
    // Review P2: the popup can open on a screen whose scale differs from the
    // main window's; size the first open by the popup's own DPI.
    if (!has_placement_ && kind_ != "messages") {
      const UINT own_dpi = GetDpiForWindow(window_);
      if (own_dpi != create_dpi) {
        RECT created{};
        GetWindowRect(window_, &created);
        SetWindowPos(window_, nullptr, 0, 0,
                     MulDiv(kind_ == "notifications" ? 340 : 300, own_dpi, 96),
                     created.bottom - created.top,
                     SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
      }
    }
    if (has_placement_) {
      auto placement = placement_; placement.showCmd = SW_HIDE; placement.flags = 0;
      SetWindowPlacement(window_, &placement);
    }
    BOOL dark = TRUE;
    DwmSetWindowAttribute(window_, 20, &dark, sizeof(dark));
    const COLORREF border_color = DWMWA_COLOR_NONE;
    DwmSetWindowAttribute(window_, DWMWA_BORDER_COLOR, &border_color,
                          sizeof(border_color));
    icon_mirror_.Attach(owner_, window_);
    return true;
  }
  bool CreateEngine() {
#ifdef STARBRIDGE_FRIENDS_TEST
    frame_before_engine_ = native_frame_ && IsWindowVisible(window_);
#endif
    RECT client{}; GetClientRect(window_, &client);
    flutter::DartProject project(data_path_);
    project.set_dart_entrypoint(kind_ + "Main");
    // Skia, like the main window and the menu. Release, 12-05: engine run
    // ~1.4 s on Impeller (it blocks this thread, so the main window froze
    // and the click waited) vs ~30 ms on Skia.
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
    controller_ = std::make_unique<flutter::FlutterViewController>(client.right, client.bottom, project);
    if (!controller_->engine() || !controller_->view()) {
      controller_.reset(); return false;
    }
    const HWND child = controller_->view()->GetNativeWindow();
    SetParent(child, window_);
    SetWindowLongPtrW(child, GWL_STYLE, GetWindowLongPtrW(child, GWL_STYLE) | WS_CHILD);
    SetPropW(child, kChildOwner, this);
    child_proc_ = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
        child, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ChildProc)));
    // The child stays hidden until Reveal; preparing never activates a window.
    Resize(); ShowWindow(child, SW_HIDE);
    frame_pressure_ = std::make_unique<frame_pressure::Channel>(
        controller_->engine()->messenger());
    secondary_ = std::make_unique<Channel>(controller_->engine()->messenger(),
        "starbridge/" + kind_ + "-surface", &flutter::StandardMethodCodec::GetInstance());
    secondary_->SetMethodCallHandler([this](const auto& call, auto result) {
      if (call.method_name() == "ready") {
        dart_ready_ = true; result->Success(Value(ChildSnapshot())); sent_zoomed_ = -1; WindowState(); Reveal(); return;
      }
      if (call.method_name() == "title" && kind_ == "messages") {
        // "(N) conversation · Chat · SCM StarBridge", composed by the chat
        // engine (ChatFlash074). Presentation only; bounded and non-empty.
        const auto* text = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
        const std::wstring title = text ? WideTitle(*text) : std::wstring();
        if (title.empty()) { result->Error("messages.invalid_title", "Invalid title."); return; }
        SetWindowTextW(window_, title.c_str());
        result->Success(); return;
      }
      if (call.method_name() == "windowControl") {
        const auto* command = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
        if (!wanted_ || !command) { result->Success(); return; }
        if (*command == "close") Hide();
        else if (*command == "minimize") ShowWindow(window_, SW_MINIMIZE);
        else if (*command == "toggleMaximize") {
          if (Maximizable()) ShowWindow(window_, IsZoomed(window_) ? SW_RESTORE : SW_MAXIMIZE);
        }
        else { result->NotImplemented(); return; }
        result->Success(); return;
      }
      const auto* map = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
      if (call.method_name() == "rpc" && kind_ != "friends") {
        const auto* op = map && Field(*map, "op") ? std::get_if<std::string>(Field(*map, "op")) : nullptr;
        if ((!wanted_ && !HiddenDraftRpc(kind_, op)) || !map || Number(*map, "opening") != Number(snapshot_, "opening")) {
          result->Error("window.closed", "Window is not current."); return;
        }
        if (op && (*op == "serviceUpdate" || *op == "navigate" || *op == "openInvite" || *op == "sendInvite" || *op == "profile" || *op == "openOrder")) {
          ShowWindow(owner_, IsIconic(owner_) ? SW_RESTORE : SW_SHOW);
          SetForegroundWindow(owner_);
        }
        if (const char* refusal = SocialReadRefusal(window_, *map)) {
          result->Error(refusal, "Read viewport is not active."); return;
        }
        auto completion = std::shared_ptr<Result>(std::move(result));
        const auto alive = alive_;
        primary_.InvokeMethod("rpc", std::make_unique<Value>(*map),
            std::make_unique<flutter::MethodResultFunctions<Value>>(
              [alive, completion](const Value* value) { if (*alive) completion->Success(value ? *value : Value()); },
              [alive, completion](const std::string& code, const std::string&, const Value*) {
                if (*alive) completion->Error(code, "Window request failed.");
              },
              [alive, completion]() { if (*alive) completion->NotImplemented(); }));
        return;
      }
      if (call.method_name() == "painted") {
        if (map && Number(*map, "opening") == Number(snapshot_, "opening")) {
          dart_ready_ = true;
          if (wanted_) { painted_opening_ = Number(*map, "opening"); Reveal(); }
        }
        result->Success(); return;
      }
      if (call.method_name() != "action" || !wanted_ || !map ||
          Number(*map, "opening") != Number(snapshot_, "opening") ||
          Number(*map, "revision") != Number(snapshot_, "revision")) {
        result->Success(Value(false)); return;
      }
      const auto* action = Field(*map, "action") ? std::get_if<std::string>(Field(*map, "action")) : nullptr;
      if (action && (*action == "serviceUpdate" || *action == "chat" || *action == "profile" || *action == "messages" ||
                     *action == "accountSafety" || *action == "openMain")) {
        ShowWindow(owner_, IsIconic(owner_) ? SW_RESTORE : SW_SHOW);
        SetForegroundWindow(owner_);
      }
      auto completion = std::shared_ptr<Result>(std::move(result));
      const auto alive = alive_;
      primary_.InvokeMethod("action", std::make_unique<Value>(*map),
          std::make_unique<flutter::MethodResultFunctions<Value>>(
            [alive, completion](const Value* value) {
              if (*alive) completion->Success(value ? *value : Value(false));
            },
            [alive, completion](const std::string&, const std::string&, const Value*) {
              if (*alive) completion->Success(Value(false));
            },
            [alive, completion]() { if (*alive) completion->Success(Value(false)); }));
    });
    const HWND window = window_; const auto alive = alive_;
    controller_->engine()->SetNextFrameCallback([alive, window]() {
      if (*alive) PostMessageW(window, kFrameReady, 0, 0);
    });
    controller_->ForceRedraw(); return true;
  }
  void Resize() {
    if (!controller_) return;
    RECT rect{}; GetClientRect(window_, &rect);
    // No forced repaint of the whole child per WM_SIZE: Flutter draws the new
    // size itself; a full invalidate made edge drags flicker.
    MoveWindow(controller_->view()->GetNativeWindow(), 0, 0, rect.right, rect.bottom, FALSE);
  }
  void WindowState(bool inactive = false) {
    const bool active = !inactive && has_content_ && wanted_ && IsWindowVisible(window_) && !IsIconic(window_) && GetForegroundWindow() == window_;
    // Only real changes cross the channels: WM_SIZE arrives many times per
    // edge drag and each message used to wake Dart.
    const int zoomed = IsZoomed(window_) ? 1 : 0, opening = Number(snapshot_, "opening");
    if (secondary_ && zoomed == sent_zoomed_ && active == sent_active_ && opening == sent_opening_) return;
    if (secondary_) { sent_zoomed_ = zoomed; sent_active_ = active; sent_opening_ = opening; }
    if (secondary_) secondary_->InvokeMethod("windowState",
        std::make_unique<Value>(IsZoomed(window_) != FALSE));
    if (secondary_) secondary_->InvokeMethod("viewportActive", std::make_unique<Value>(
        active));
    if (kind_ != "friends") primary_.InvokeMethod("viewportActive", std::make_unique<Value>(Map{
      {Value("opening"), Value(Number(snapshot_, "opening"))}, {Value("active"), Value(active)}}));
  }
  LRESULT HitTest(HWND window, LPARAM point) const {
    RECT rect{}; GetWindowRect(window, &rect);
    const int x = GET_X_LPARAM(point), y = GET_Y_LPARAM(point);
    if (x < rect.left || x >= rect.right || y < rect.top || y >= rect.bottom) return HTCLIENT;
    UINT dpi = GetDpiForWindow(window); if (!dpi) dpi = 96;
    if (!IsZoomed(window)) {
      const int border = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      const bool left = x < rect.left + border, right = x >= rect.right - border;
      const bool top = y < rect.top + border, bottom = y >= rect.bottom - border;
      if (top && left) return HTTOPLEFT;
      if (top && right) return HTTOPRIGHT;
      if (bottom && left) return HTBOTTOMLEFT;
      if (bottom && right) return HTBOTTOMRIGHT;
      if (left) return HTLEFT;
      if (right) return HTRIGHT;
      if (top) return HTTOP;
      if (bottom) return HTBOTTOM;
    }
    // The 34-high Flutter header has two 44-wide buttons in popups and
    // three in messages. Native caption handling preserves drag and Snap.
    const int buttons_width = kind_ == "messages" ? 132 : 88;
    if (y < rect.top + MulDiv(34, dpi, 96) &&
        x < rect.right - MulDiv(buttons_width, dpi, 96)) return HTCAPTION;
    return HTCLIENT;
  }
  static LRESULT CALLBACK ChildProc(HWND child, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<Impl*>(GetPropW(child, kChildOwner));
    if (!self || !self->child_proc_) return DefWindowProcW(child, message, wparam, lparam);
    if (message == WM_NCHITTEST && self->HitTest(self->window_, lparam) != HTCLIENT) return HTTRANSPARENT;
    return CallWindowProcW(self->child_proc_, child, message, wparam, lparam);
  }
  void Reveal() {
    if (!wanted_ || !dart_ready_ || !frame_ready_ ||
        painted_opening_ != Number(snapshot_, "opening") || !awaiting_paint_) return;
    KillTimer(window_, kReadyTimeout);
    awaiting_paint_ = false; native_frame_ = false; has_content_ = true;
    ShowWindow(controller_->view()->GetNativeWindow(), SW_SHOWNOACTIVATE);
    // An already visible frame belongs to the user: handoff must preserve a
    // minimize or focus switch made while Flutter was painting.
    if (!IsWindowVisible(window_)) ShowTopLevel();
    if (!IsIconic(window_) && GetActiveWindow() == window_)
      SetFocus(controller_->view()->GetNativeWindow());
    WindowState();
    CompleteShow();
    primary_.InvokeMethod("contentShown", std::make_unique<Value>(Map{
      {Value("opening"), Value(Number(snapshot_, "opening"))}}));
  }
  void CompleteShow() {
    if (show_result_) {
      native_shown_ = true;
      show_result_->Success(Value(true)); show_result_.reset();
    }
  }
  void FailOpening() {
    // A completed show cannot be answered twice. Notify the primary to use
    // the same page fallback when an already visible opening times out.
    const bool answered = !show_result_;
    if (answered) primary_.InvokeMethod("openingFailed", std::make_unique<Value>(Map{
      {Value("opening"), Value(Number(snapshot_, "opening"))}}));
    Hide();
  }
  void ShowTopLevel() {
    RECT rect{}; GetWindowRect(window_, &rect);
    MONITORINFO monitor{sizeof(monitor)};
    if (!IsZoomed(window_) && !IsIconic(window_) &&
        GetMonitorInfoW(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST), &monitor)) {
      const LONG width = std::min(rect.right - rect.left, monitor.rcWork.right - monitor.rcWork.left);
      const LONG height = std::min(rect.bottom - rect.top, monitor.rcWork.bottom - monitor.rcWork.top);
      SetWindowPos(window_, nullptr,
          std::clamp(rect.left, monitor.rcWork.left, monitor.rcWork.right - width),
          std::clamp(rect.top, monitor.rcWork.top, monitor.rcWork.bottom - height),
          width, height, SWP_NOACTIVATE | SWP_NOZORDER);
    }
    EnableWindow(window_, TRUE);
#ifdef STARBRIDGE_FRIENDS_TEST
    // Repeated teardown probes must not take focus from the maintainer.
    if (fixture_no_activate_) {
      ShowWindow(window_, SW_SHOWNOACTIVATE);
      WindowState(); return;
    }
#endif
    ShowWindow(window_, restore_zoomed_ ? SW_MAXIMIZE : IsIconic(window_) ? SW_RESTORE : SW_SHOW);
    restore_zoomed_ = false;
    // New direct messages now flash this window instead of the main one.
    if (kind_ == "messages") TaskbarAttention::SetChatWindow(window_);
    SetForegroundWindow(window_);
    SetFocus(has_content_ && controller_ ? controller_->view()->GetNativeWindow() : window_);
    WindowState();
  }
  void Update() {
    // Native creation can finish after Dart's first ready request. Push the
    // snapshot as well: Flutter buffers it until the presentation handler is
    // registered, and the painted acknowledgement proves readiness either way.
    if (secondary_) secondary_->InvokeMethod("snapshot", std::make_unique<Value>(ChildSnapshot()));
  }
  Map ChildSnapshot() const {
    auto snapshot = snapshot_;
    if (!retained_state_.empty()) snapshot[Value("retainedState")] = Value(retained_state_);
    return snapshot;
  }
  void Hide() {
    wanted_ = false;
    awaiting_paint_ = false; native_frame_ = false;
    if (window_) KillTimer(window_, kReadyTimeout);
    if (show_result_) { show_result_->Success(Value(false)); show_result_.reset(); }
    if (window_) {
      ShowWindow(window_, SW_HIDE);
      EnableWindow(window_, FALSE);
      if (kind_ == "messages") TaskbarAttention::SetChatWindow(nullptr);
    }
    primary_.InvokeMethod("hidden", std::make_unique<Value>(Map{
      {Value("opening"), Value(Number(snapshot_, "opening"))}}));
    WindowState();
  }
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<Impl*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<Impl*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (!self) return DefWindowProcW(window, message, wparam, lparam);
    if (message == SmallIconVariantChangedMessage() || message == WM_DPICHANGED)
      self->icon_mirror_.Refresh();
    if (message == WM_TIMER && wparam == kDraftReclaimTimeout) {
      KillTimer(window, kDraftReclaimTimeout);
      // Reclaim has no destructive override and never accepts a late reply.
      self->reclaim_drafts_.Cancel();
      auto completion = std::move(self->pending_capture_);
      if (completion) completion->Success(Value(false));
      return 0;
    }
    if (message == kReclaim) {
      auto completion = std::move(self->pending_reclaim_);
      const bool reclaim = completion && wparam == self->reclaim_epoch_ && self->Reclaimable();
      if (reclaim) {
        self->retained_state_ = std::move(self->candidate_state_);
        if (!self->lease_retired_)
          self->snapshot_[Value("retainedState")] = Value(self->retained_state_);
        self->placement_ = {sizeof(WINDOWPLACEMENT)};
        self->has_placement_ = GetWindowPlacement(window, &self->placement_) != FALSE;
        self->restore_zoomed_ = self->Maximizable() && IsZoomed(window);
        self->DestroyEngineWindow();
      }
      self->candidate_state_.clear();
      if (completion) completion->Success(Value(reclaim));
      return 0;
    }
    if (message == WM_ERASEBKGND) {
      // The class has no brush. Outside the native frame (which WM_PAINT
      // draws) fill with the surface colour, so area exposed by an edge drag
      // matches the window instead of flashing black.
      if (self->native_frame_) return 1;
      if (self->surface_known_) {
        RECT rect{}; GetClientRect(window, &rect);
        const HBRUSH brush = CreateSolidBrush(OpeningFrame::Color(self->surface_colour_, self->surface_colour_));
        FillRect(reinterpret_cast<HDC>(wparam), &rect, brush); DeleteObject(brush);
        return 1;
      }
      // No colour received yet: default handling (no brush, nothing painted).
    }
    // D622: friends and notifications never maximize (no caption double-click,
    // Win+Up or system menu); chat still does.
    if (!self->Maximizable() &&
        ((message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_MAXIMIZE) ||
         (message == WM_NCLBUTTONDBLCLK && wparam == HTCAPTION))) return 0;
    if (message == WM_PAINT && self->native_frame_) {
      PAINTSTRUCT paint{}; const HDC dc = BeginPaint(window, &paint);
      self->opening_frame_.Paint(window, dc); EndPaint(window, &paint); return 0;
    }
    if (message == WM_NCCALCSIZE) {
      auto* rect = wparam ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                          : reinterpret_cast<RECT*>(lparam);
      MONITORINFO monitor{sizeof(monitor)};
      if (rect && IsZoomed(window) && GetMonitorInfoW(
          MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) *rect = monitor.rcWork;
      return 0;
    }
    if (message == WM_NCACTIVATE) {
      // The Flutter surface owns the complete frame; suppress the system's
      // transient activation border, as on the primary window.
      return TRUE;
    }
    if (message == WM_NCHITTEST) return self->HitTest(window, lparam);
    // Feedback 14 (12-03): the drag strip shows the move cursor, not the arrow.
    if (message == WM_SETCURSOR && LOWORD(lparam) == HTCAPTION) {
      SetCursor(LoadCursor(nullptr, IDC_SIZEALL));
      return TRUE;
    }
    if (message == WM_CLOSE) { self->Hide(); return 0; }
    if (message == WM_TIMER && wparam == kRetiredTimeout) {
      const bool armed = self->retired_timer_;
      self->CancelRetiredTimer();
      if (armed) self->Reclaim(std::make_unique<flutter::MethodResultFunctions<Value>>(
          [](const Value*) {}, [](const std::string&, const std::string&, const Value*) {}, []() {}));
      return 0;
    }
    if (message == WM_TIMER && wparam == kReadyTimeout) {
      if (self->awaiting_paint_) self->FailOpening();
      return 0;
    }
    if (message == kFrameReady) { self->frame_ready_ = true; self->Reveal(); return 0; }
    if (message == WM_GETMINMAXINFO) {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      UINT dpi = GetDpiForWindow(window); if (!dpi) dpi = 96;
      // D573: friends 300, notifications 340, chat 600 (DIP).
      const int min_width = self->kind_ == "messages" ? 600 : self->kind_ == "notifications" ? 340 : 300;
      info->ptMinTrackSize = {MulDiv(min_width, dpi, 96), MulDiv(420, dpi, 96)};
      MONITORINFO monitor{sizeof(monitor)};
      if (GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) {
        info->ptMaxPosition = {monitor.rcWork.left - monitor.rcMonitor.left,
                              monitor.rcWork.top - monitor.rcMonitor.top};
        info->ptMaxSize = {monitor.rcWork.right - monitor.rcWork.left,
                          monitor.rcWork.bottom - monitor.rcWork.top};
      }
      return 0;
    }
    if (message == WM_DPICHANGED) {
      const auto* rect = reinterpret_cast<RECT*>(lparam);
      SetWindowPos(window, nullptr, rect->left, rect->top,
          rect->right-rect->left, rect->bottom-rect->top, SWP_NOZORDER | SWP_NOACTIVATE);
    }
    if (message == WM_SIZE) {
      if (wparam != SIZE_MINIMIZED) self->Resize();
      self->WindowState();
    }
    if (message == WM_ACTIVATE) {
      self->WindowState(LOWORD(wparam) == WA_INACTIVE);
      if (LOWORD(wparam) != WA_INACTIVE) PostMessageW(window, kViewportChanged, 0, 0);
    }
    if (message == kViewportChanged) { self->WindowState(); return 0; }
    if (message == WM_SETFOCUS && self->controller_ && self->has_content_ && self->wanted_ && IsWindowVisible(window)) {
      SetFocus(self->controller_->view()->GetNativeWindow());
    }
    if (self->controller_) {
      const auto handled = self->controller_->HandleTopLevelWindowProc(window, message, wparam, lparam);
      if (handled) return *handled;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }
  HWND owner_, window_ = nullptr;
  bool main_active_at_show_ = false, native_shown_ = false;
  static constexpr UINT kReclaim = WM_APP + 0x75;
  size_t reclaim_epoch_ = 0;
  static constexpr UINT_PTR kDraftReclaimTimeout = 0x5363;
  DraftExitConfirmation reclaim_drafts_;
  std::shared_ptr<Result> pending_capture_;
  WINDOWPLACEMENT placement_{sizeof(WINDOWPLACEMENT)};
  bool has_placement_ = false, restore_zoomed_ = false;
  Map retained_state_, candidate_state_;
  bool lease_retired_ = false, retired_timer_ = false;
  std::shared_ptr<Result> pending_reclaim_;
  std::wstring data_path_;
  std::string kind_;
  bool wanted_ = false, dart_ready_ = false, frame_ready_ = false;
  int painted_opening_ = -1;
  int sent_zoomed_ = -1, sent_opening_ = -1; bool sent_active_ = false;
  // Last surface background from a frame map; survives snapshots without one.
  uint32_t surface_colour_ = 0; bool surface_known_ = false;
#ifdef STARBRIDGE_FRIENDS_TEST
  bool frame_before_engine_ = false;
  bool fixture_no_activate_ = false;
#endif
  OpeningFrame opening_frame_{};
  bool frame_valid_ = false, native_frame_ = false, has_content_ = false, awaiting_paint_ = false;
  std::unique_ptr<Result> show_result_;
  Map snapshot_;
  std::shared_ptr<std::atomic_bool> alive_;
  Channel primary_;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<Channel> secondary_;
  std::unique_ptr<frame_pressure::Channel> frame_pressure_;
  WNDPROC child_proc_ = nullptr;
  NativeWindowIconMirror icon_mirror_;
};

FriendsWindowBridge::FriendsWindowBridge(HWND owner, flutter::BinaryMessenger* messenger, std::wstring data_path, std::string kind)
    : impl_(std::make_unique<Impl>(owner, messenger, std::move(data_path), std::move(kind))) {}
FriendsWindowBridge::~FriendsWindowBridge() = default;
