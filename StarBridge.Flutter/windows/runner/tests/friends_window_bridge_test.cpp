#include "social_read_admission.h"
#include "friends_window_bridge.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <cstdio>
#include <map>
#include <chrono>
#include <functional>
#include <atomic>
#include <thread>

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
int64_t UtcMilliseconds() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count();
}
class Messenger : public flutter::BinaryMessenger {
 public:
  std::map<std::string, flutter::BinaryMessageHandler> handlers;
  Value reply;
  bool answered = false;
  std::string kind = "friends";
  mutable std::map<std::string, int> events;
  std::map<std::string, int> replies;
  void Send(const std::string&, const uint8_t* data, size_t size, flutter::BinaryReply callback) const override {
    const auto call = flutter::StandardMethodCodec::GetInstance().DecodeMethodCall(data, size);
    if (call) ++events[call->method_name()];
    if (callback) callback(nullptr, 0);
  }
  void SetMessageHandler(const std::string& name, flutter::BinaryMessageHandler handler) override {
    handlers[name] = std::move(handler);
  }
  void Call(const char* method, Value args = Value()) {
    answered = false;
    const auto& codec = flutter::StandardMethodCodec::GetInstance();
    auto bytes = codec.EncodeMethodCall(flutter::MethodCall<Value>(method, std::make_unique<Value>(args)));
    handlers.at("starbridge/" + kind + "-primary")(bytes->data(), bytes->size(),
      [this, method = std::string(method)](const uint8_t* data, size_t count) {
        ++replies[method];
        if (!data || count == 0) {
          answered = true; reply = Value("notImplemented"); return;
        }
        class Response : public flutter::MethodResult<Value> {
         public:
          explicit Response(Messenger* owner) : owner_(owner) {}
         protected:
          void SuccessInternal(const Value* value) override { owner_->reply = value ? *value : Value(); }
          void ErrorInternal(const std::string& code, const std::string&, const Value*) override { owner_->reply = Value(code); }
          void NotImplementedInternal() override { owner_->reply = Value("notImplemented"); }
         private:
          Messenger* owner_;
        } response(this);
        answered = true;
        flutter::StandardMethodCodec::GetInstance().DecodeAndProcessResponseEnvelope(data, count, &response);
      });
  }
};

// Isolated fixture only; never bootstraps account/Host or reads user settings.
// The opening checks briefly show the fixture's native frame, not the product.
int wmain(int argc, wchar_t** argv) {
  // The runner is per-monitor DPI aware (manifest); without this, GetDpiForWindow
  // reports 96 and window sizes are virtualized at other scales.
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  if (argc != 2 && argc != 3) return 2;
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  HWND owner = CreateWindowExW(0, L"STATIC", L"Fixture", WS_OVERLAPPEDWINDOW,
      0, 0, 100, 100, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  int failed = 0;
  auto check = [&failed](bool ok, const char* name) {
    printf("%s|%s\n", ok ? "PASS" : "FAIL", name); if (!ok) ++failed;
  };
  Messenger messenger;
  if (argc == 3) {
    const std::wstring kind(argv[2]);
    if (kind != L"messages" && kind != L"notifications") return 2;
    messenger.kind = kind == L"messages" ? "messages" : "notifications";
  }
  const Map frame{{Value("background"), Value(int64_t{0xff202020})},
                  {Value("border"), Value(int64_t{0xff505050})},
                  {Value("caption"), Value(int64_t{0xff303030})},
                  {Value("captionLine"), Value(int64_t{0xff606060})},
                  {Value("titleColor"), Value(int64_t{0xffeeeeee})},
                  {Value("title"), Value("Fixture")}};
  {
    FriendsWindowBridge bridge(owner, &messenger, argv[1], messenger.kind);
    Map health{{Value("opening"), Value(1)}, {Value("scope"), Value("fixture")},
               {Value("revision"), Value(1)}, {Value("healthy"), Value(true)},
               {Value("leaseMilliseconds"), Value(3000)},
               {Value("sentAtUtcMilliseconds"), Value(UtcMilliseconds())}};
    if (messenger.kind == "messages") {
      messenger.Call("activityHealth");
      check(messenger.reply == Value("friends.invalid_activity_health"), "reject absent messages health envelope");
      messenger.Call("activityHealth", Value(health));
      check(messenger.reply == Value(false), "health cannot prepare or reveal a window");
      auto invalid = health; invalid[Value("leaseMilliseconds")] = Value(3001);
      messenger.Call("activityHealth", Value(invalid));
      check(messenger.reply == Value("friends.invalid_activity_health"), "bound messages health lease");
      invalid = health; invalid[Value("extra")] = Value("fixture");
      messenger.Call("activityHealth", Value(invalid));
      check(messenger.reply == Value("friends.invalid_activity_health"), "health cannot forward extra payload fields");
    } else {
      messenger.Call("activityHealth", Value(health));
      check(messenger.reply == Value("notImplemented"), "health is scoped to messages kind");
    }
    // D561 idle warm-up: build hidden, never show or activate, then reuse.
    messenger.Call("prepare");
    check(messenger.answered && messenger.reply == Value(true), "idle prepare builds the auxiliary engine");
    const HWND prepared = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
    check(prepared && !IsWindowVisible(prepared), "prepared window stays hidden");
    check(GetForegroundWindow() != prepared, "prepare does not activate the window");
    messenger.Call("prepare");
    check(messenger.reply == Value(true) &&
          FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr) == prepared,
          "second prepare reuses the prepared window");
    messenger.Call("show");
    check(messenger.answered && messenger.reply == Value("friends.invalid_snapshot"), "reject invalid snapshot");
    Map snapshot{{Value("opening"), Value(1)}, {Value("revision"), Value(1)},
                 {Value("view"), Value("{\"state\":\"loading\",\"scope\":\"fixture\",\"targetVersion\":0}")}};
    if (messenger.kind == "messages") snapshot[Value("activityScope")] = Value("fixture");
    messenger.Call("show", Value(snapshot));
    HWND window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
    check(window == prepared, "first opening reuses the prepared engine");
    check(window && !IsWindowVisible(window), "first opening waits for rendered presentation");
    {
      const auto refusal = [window](Map request) {
        const char* text = SocialReadRefusal(window, request);
        return std::string(text ? text : "");
      };
      check(refusal({{Value("op"), Value("trade")}, {Value("operation"), Value("read")}}) == "window.inactive",
            "trade chat read is refused while the window is hidden and not foreground");
      check(refusal({{Value("op"), Value("markRead")}}) == "window.inactive",
            "markRead is still refused while the window is inactive");
      check(refusal({{Value("op"), Value("trade")}, {Value("operation"), Value("history")}}).empty(),
            "trade chat history is not gated by the read viewport");
    }
    check(window && SendMessageW(window, WM_NCACTIVATE, TRUE, 0) == TRUE,
          "custom social frame suppresses native activation border paint");
    SendMessageW(window, WM_CLOSE, 0, 0);
    check(messenger.answered && messenger.reply == Value(false), "close cancels pending reveal");
    const auto start = GetTickCount64();
    bool ready = false;
    while (!ready && GetTickCount64() - start < 20000) {
      MSG message{};
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message); DispatchMessageW(&message);
      }
      messenger.Call("fixtureStatus");
      const auto* status = std::get_if<Map>(&messenger.reply);
      ready = status && status->at(Value("dartReady")) == Value(true);
      Sleep(10);
    }
    check(ready, "real friendsMain engine completes channel handshake");
    if (messenger.kind == "messages") {
      health[Value("sentAtUtcMilliseconds")] = Value(UtcMilliseconds());
      messenger.Call("activityHealth", Value(health));
      check(messenger.reply == Value(false), "hidden window rejects health forwarding");
    }
    // Approval prompts/other apps may change global foreground during a probe.
    // Assert this fixture cannot activate, rather than requiring the whole OS
    // to keep the same unrelated foreground window for twenty seconds.
    const HWND foreground = GetForegroundWindow();
    check(!IsWindowVisible(window), "closed window stays hidden after handshake");
    check(foreground != window, "closed friends window is not foreground");
    check(foreground != owner, "main window is not activated by hidden preparation");
    check(!IsChild(window, foreground), "hidden Flutter child is not foreground");
    check(IsWindow(owner) != FALSE, "friends close preserves main window");
    const auto style = GetWindowLongPtrW(window, GWL_STYLE);
    const bool maximizable = messenger.kind == "messages";
    check((style & WS_MINIMIZEBOX) != 0, "social window retains minimize box");
    check(((style & WS_MAXIMIZEBOX) != 0) == maximizable,
          "only messages retains maximize box");
    check(GetClassLongPtrW(window, GCLP_HBRBACKGROUND) == 0,
          "social window class has no background brush");
    const HDC erase_dc = CreateCompatibleDC(nullptr);
    check(erase_dc && SendMessageW(window, WM_ERASEBKGND, reinterpret_cast<WPARAM>(erase_dc), 0) == 0,
          "erase without a known surface colour keeps default handling");
    if (erase_dc) DeleteDC(erase_dc);
    if (!maximizable) {
      SendMessageW(window, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
      check(!IsZoomed(window), "system maximize is ignored");
      SendMessageW(window, WM_NCLBUTTONDBLCLK, HTCAPTION, 0);
      check(!IsZoomed(window), "caption double click cannot maximize");
    }
    check((style & WS_THICKFRAME) && !(style & WS_CAPTION) && (style & WS_SYSMENU), "integrated frame retains native resizing and system menu");
    check(GetWindow(window, GW_OWNER) == nullptr && !(GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_TOPMOST), "independent ordinary desktop window");
    if (!maximizable) {
      // 12-03 plan: friends 300 and notifications 340 DIP wide on first open.
      RECT first{}; GetWindowRect(window, &first);
      const int open_width = messenger.kind == "notifications" ? 340 : 300;
      check(first.right - first.left == MulDiv(open_width, GetDpiForWindow(window), 96),
            "first open width matches kind in DIP");
    }
    SetWindowPos(window, nullptr, 0, 0, 520, 760, SWP_NOACTIVATE | SWP_NOZORDER);
    RECT client{}, child{};
    GetClientRect(window, &client); GetClientRect(GetWindow(window, GW_CHILD), &child);
    check(client.right == child.right && client.bottom == child.bottom, "resizing fills client area");
    RECT outer{}; GetWindowRect(window, &outer);
    check(client.right == outer.right - outer.left && client.bottom == outer.bottom - outer.top,
          "no separate system caption or frame strip");
    const UINT dpi = GetDpiForWindow(window);
    auto point = [&](int x, int y) { return MAKELPARAM(outer.left + MulDiv(x, dpi, 96),
                                                     outer.top + MulDiv(y, dpi, 96)); };
    check(SendMessageW(window, WM_NCHITTEST, 0, point(80, 18)) == HTCAPTION, "integrated header is a native drag target");
    check(SendMessageW(window, WM_SETCURSOR, reinterpret_cast<WPARAM>(window), MAKELPARAM(HTCAPTION, WM_MOUSEMOVE)) == TRUE &&
          GetCursor() == LoadCursor(nullptr, IDC_SIZEALL), "drag strip shows the move cursor");
    check(SendMessageW(GetWindow(window, GW_CHILD), WM_NCHITTEST, 0, point(80, 18)) == HTTRANSPARENT,
          "Flutter child passes caption dragging to native parent");
    check(SendMessageW(window, WM_NCHITTEST, 0, point(1, 1)) == HTTOPLEFT, "corner still resizes");
    check(SendMessageW(window, WM_NCHITTEST, 0, MAKELPARAM(outer.right - MulDiv(22, dpi, 96), outer.top + MulDiv(18, dpi, 96))) == HTCLIENT,
          "caption button area remains interactive Flutter content");
    const int buttons_width = messenger.kind == "messages" ? 132 : 88;
    auto hit = [&](LPARAM at) { return SendMessageW(window, WM_NCHITTEST, 0, at); };
    auto caption_point = [&](int from_right) {
      return MAKELPARAM(outer.right - MulDiv(from_right, dpi, 96),
                        outer.top + MulDiv(18, dpi, 96));
    };
    check(hit(caption_point(buttons_width + 1)) == HTCAPTION,
          "drag strip reaches the kind-specific button boundary (friends/notifications 88, messages 132 DIP)");
    check(hit(caption_point(buttons_width)) == HTCLIENT,
          "kind-specific button boundary stays interactive Flutter content");
    check(hit(caption_point(110)) ==
              (messenger.kind == "messages" ? HTCLIENT : HTCAPTION),
          "blank third-button space is draggable only in friends and notifications");
    check(SendMessageW(window, WM_NCHITTEST, 0, point(80, 100)) == HTCLIENT, "roster is not draggable caption");
    MINMAXINFO limits{}; SendMessageW(window, WM_GETMINMAXINFO, 0, reinterpret_cast<LPARAM>(&limits));
    const int min_width = maximizable ? 600 : messenger.kind == "notifications" ? 340 : 300;
    check(limits.ptMinTrackSize.x == MulDiv(min_width, dpi, 96),
          "minimum tracking width matches kind in DIP");
    MONITORINFO monitor{sizeof(monitor)};
    GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
    check(limits.ptMaxSize.x == monitor.rcWork.right - monitor.rcWork.left &&
          limits.ptMaxSize.y == monitor.rcWork.bottom - monitor.rcWork.top, "maximize respects work area");
    snapshot[Value("opening")] = Value(2);
    messenger.Call("show", Value(snapshot));
    check(FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr) == window, "reopening reuses native window");
    if (messenger.kind != "friends") {
      RECT viewport{}; GetClientRect(window, &viewport);
      const LPARAM size = MAKELPARAM(viewport.right, viewport.bottom);
      SendMessageW(window, WM_SIZE, SIZE_RESTORED, size);
      const int events_before = messenger.events["viewportActive"];
      check(events_before > 0, "primary observes viewport activity before deduplication probe");
      for (int repeat = 0; repeat < 4; ++repeat)
        SendMessageW(window, WM_SIZE, SIZE_RESTORED, size);
      check(messenger.events["viewportActive"] == events_before,
            "unchanged size state does not repeat primary viewport activity");
    }
    if (messenger.kind == "messages") {
      health[Value("opening")] = Value(2);
      health[Value("sentAtUtcMilliseconds")] = Value(UtcMilliseconds());
      messenger.Call("activityHealth", Value(health));
      check(messenger.reply == Value(true), "forward bounded health to existing messages engine");
      check(!IsWindowVisible(window), "health does not acknowledge painted readiness or reveal");
      auto stale = health; stale[Value("scope")] = Value("retired");
      messenger.Call("activityHealth", Value(stale));
      check(messenger.reply == Value(false), "reject former messages scope health");
      stale = health; stale[Value("opening")] = Value(1);
      messenger.Call("activityHealth", Value(stale));
      check(messenger.reply == Value(false), "reject former messages opening health");
      stale = health; stale[Value("sentAtUtcMilliseconds")] = Value(UtcMilliseconds() - 3001);
      messenger.Call("activityHealth", Value(stale));
      check(messenger.reply == Value(false), "expired health cannot gain a new lease in native forwarding");
      stale = health; stale[Value("sentAtUtcMilliseconds")] = Value(UtcMilliseconds() + 3000);
      messenger.Call("activityHealth", Value(stale));
      check(messenger.reply == Value(false), "future clock health is conservatively ignored");
    }
    SendMessageW(window, WM_CLOSE, 0, 0);
    // Deterministic opening handshake, without pumping the real engine's
    // paint acknowledgement. Exercise the production Reveal and timeout paths.
    snapshot[Value("opening")] = Value(3);
    snapshot[Value("frame")] = Value(frame);
    messenger.Call("show", Value(snapshot));
    check(messenger.answered && messenger.reply == Value(true) && IsWindowVisible(window),
          "valid frame is visible and show succeeds before paint");
    check(!(GetWindowLongPtrW(GetWindow(window, GW_CHILD), GWL_STYLE) & WS_VISIBLE),
          "Flutter child stays hidden before this opening paints");
    SendMessageW(window, WM_TIMER, 0x5346, 0);
    check(!IsWindowVisible(window), "ready timeout hides the native frame");
    check(messenger.events["openingFailed"] == 1, "timeout notifies page fallback after early show reply");
    auto invalid_frame = frame; invalid_frame[Value("titleColor")] = Value("invalid");
    snapshot[Value("frame")] = Value(invalid_frame);
    messenger.Call("show", Value(snapshot));
    check(!messenger.answered && !IsWindowVisible(window), "invalid frame preserves wait for paint");
    SendMessageW(window, WM_CLOSE, 0, 0);
    snapshot[Value("frame")] = Value(frame);
    snapshot[Value("opening")] = Value(4);
    messenger.Call("show", Value(snapshot));
    const auto paint_start = GetTickCount64();
    while (!IsWindowVisible(GetWindow(window, GW_CHILD)) && GetTickCount64() - paint_start < 10000) {
      MSG message{};
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message); DispatchMessageW(&message);
      }
      Sleep(10);
    }
    check(IsWindowVisible(GetWindow(window, GW_CHILD)), "painted acknowledgement shows the Flutter child");
    {
      // Edge drags expose client area before Flutter's next frame: it must
      // be the surface colour from the frame map, not black.
      const HDC screen = GetDC(nullptr);
      const HDC paint_dc = CreateCompatibleDC(screen);
      const HBITMAP bitmap = CreateCompatibleBitmap(screen, 8, 8);
      const HGDIOBJ previous = SelectObject(paint_dc, bitmap);
      check(SendMessageW(window, WM_ERASEBKGND, reinterpret_cast<WPARAM>(paint_dc), 0) == 1 &&
            GetPixel(paint_dc, 2, 2) == RGB(0x20, 0x20, 0x20),
            "content erase fills the surface colour");
      SelectObject(paint_dc, previous); DeleteObject(bitmap); DeleteDC(paint_dc); ReleaseDC(nullptr, screen);
    }
    check(messenger.events["contentShown"] == 1, "content handoff emits a distinct loading diagnostic");
    check(GetFocus() == GetWindow(window, GW_CHILD), "painted content receives keyboard focus");
    SendMessageW(window, WM_CLOSE, 0, 0);
    snapshot[Value("opening")] = Value(5);
    messenger.Call("show", Value(snapshot));
    check(messenger.answered && messenger.reply == Value(true) &&
          IsWindowVisible(GetWindow(window, GW_CHILD)), "painted window reopens without empty frame flash");
    messenger.Call("fixturePainted");
    SendMessageW(window, WM_TIMER, 0x5346, 0);
    check(IsWindowVisible(window), "painted opening disarms ready timeout");
    SendMessageW(window, WM_CLOSE, 0, 0);
    messenger.Call("detach");
    check(!IsWindowVisible(window), "detach hides and revokes surface");
    snapshot[Value("opening")] = Value(6);
    messenger.Call("show", Value(snapshot));
    check(IsWindowVisible(window) && !IsWindowVisible(GetWindow(window, GW_CHILD)),
          "new primary lease cannot reuse detached content pixels");
    ShowWindow(window, SW_MINIMIZE);
    messenger.Call("fixturePainted");
    check(IsIconic(window), "content handoff preserves user minimization");
    // Minimizing hands activation to whatever window the system picks, and
    // other desktop windows may take the foreground at any time; what the
    // bridge must guarantee is that the handoff does not take it back.
    {
      const HWND after_handoff = GetForegroundWindow();
      check(after_handoff != window && !IsChild(window, after_handoff),
            "minimized handoff preserves foreground window");
    }
    messenger.Call("detach");
    snapshot[Value("opening")] = Value(7);
    messenger.Call("show", Value(snapshot));
    ShowWindow(owner, SW_SHOW);
    SetForegroundWindow(owner); SetFocus(owner);
    check(GetFocus() == owner, "fixture focus switches away while empty frame waits");
    const HWND switched_foreground = GetForegroundWindow();
    messenger.Call("fixturePainted");
    check(GetForegroundWindow() == switched_foreground && GetFocus() == owner,
          "content handoff preserves user focus switch");
    check(IsWindowVisible(GetWindow(window, GW_CHILD)),
          "unfocused content handoff still reveals Flutter child");
    messenger.Call("detach");
    snapshot[Value("opening")] = Value(8);
    const int shown_before_reopen = messenger.events["contentShown"];
    messenger.Call("show", Value(snapshot));
    check(IsWindowVisible(window) && !IsWindowVisible(GetWindow(window, GW_CHILD)),
          "detached reopening waits on a native frame for new content");
    // All three windows: D622 removed the friends/notifications auto-hide that
    // closed them when a test process could not take the foreground.
    {
      // Exercise the real secondary engine's painted callback after detach;
      // fixturePainted would bypass the missing-frame regression.
      const auto reopen_start = GetTickCount64();
      while (!IsWindowVisible(GetWindow(window, GW_CHILD)) && GetTickCount64() - reopen_start < 10000) {
        MSG message{};
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
          TranslateMessage(&message); DispatchMessageW(&message);
        }
        Sleep(10);
      }
      check(IsWindowVisible(GetWindow(window, GW_CHILD)),
            "detached reopening paints and reveals real Flutter content");
      check(messenger.events["contentShown"] == shown_before_reopen + 1,
            "detached reopening reports content handoff exactly once");
    }
    messenger.Call("detach");
  }
  check(FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr) == nullptr, "primary shutdown destroys auxiliary window");
  for (const bool prepare_first : {false, true}) {
    // CX-FNUX-CLICKH: the old cold fixture kept the primary HWND hidden.
    // Start from the reported maximized main window and a live mouse press;
    // speculative engine creation must not cancel that press or take focus.
    ShowWindow(owner, SW_SHOWMAXIMIZED);
    SetForegroundWindow(owner);
    SetFocus(owner);
    const HWND foreground_before = GetForegroundWindow();
    const HWND focus_before = GetFocus();
    const HWND active_before = GetActiveWindow();
    FriendsWindowBridge cold(owner, &messenger, argv[1], messenger.kind);
    if (prepare_first) {
      SetCapture(owner);
      messenger.Call("prepare");
      const HWND prepared = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
      check(messenger.answered && messenger.reply == Value(true) &&
            prepared && !IsWindowVisible(prepared),
            "cold prepare keeps auxiliary HWND hidden with maximized main");
      check(GetCapture() == owner, "cold prepare preserves primary mouse capture");
      check(GetFocus() == focus_before && GetActiveWindow() == active_before,
            "cold prepare preserves primary focus and active window");
      check(GetForegroundWindow() == foreground_before,
            "cold prepare preserves foreground during primary press");
      // Release only the capture acquired by this fixture.
      if (GetCapture() == owner) ReleaseCapture();
    }
    Map snapshot{{Value("opening"), Value(1)}, {Value("revision"), Value(1)},
                 {Value("frame"), Value(frame)},
                 {Value("view"), Value("{\"state\":\"loading\",\"scope\":\"fixture\",\"targetVersion\":0}")}};
    messenger.Call("show", Value(snapshot));
    check(messenger.answered && messenger.reply == Value(true), "cold opening answers after frame is visible");
    messenger.Call("fixtureStatus");
    check(std::get<Map>(messenger.reply).at(Value("frameBeforeEngine")) == Value(!prepare_first),
          "only unprepared cold opening constructs engine after native frame");
    const HWND window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
    check(IsWindowVisible(window) && !IsWindowVisible(GetWindow(window, GW_CHILD)),
          "cold opening keeps child hidden until content paint");
    check(GetActiveWindow() == window && GetFocus() == window,
          "first cold show activates auxiliary frame above maximized main");
    if (foreground_before == owner) {
      check(GetForegroundWindow() == window,
            "first cold click transfers foreground from main to auxiliary window");
    }
    messenger.Call("show", Value(snapshot));
    check(messenger.answered && messenger.reply == Value(true) &&
          FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr) == window,
          "second cold show focuses the same HWND without a duplicate window");
    messenger.Call("prepare");
    check(IsWindowVisible(window) && GetActiveWindow() == window,
          "late prepare cannot hide or deactivate an explicitly shown window");
    messenger.Call("detach");
  }
  ShowWindow(owner, SW_HIDE);
  {
    FriendsWindowBridge reclaimable(owner, &messenger, argv[1], messenger.kind);
    Map snapshot{{Value("opening"), Value(1)}, {Value("revision"), Value(1)},
                 {Value("frame"), Value(frame)},
                 {Value("view"), Value("{\"state\":\"loading\",\"scope\":\"fixture\",\"targetVersion\":0}")}};
    auto pump = [](const std::function<bool()>& done) {
      const auto start = GetTickCount64();
      while (!done() && GetTickCount64() - start < 10000) {
        MSG message{};
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
          TranslateMessage(&message); DispatchMessageW(&message);
        }
        Sleep(10);
      }
    };
    auto capture_reclaim = []() {
      MSG message{};
      const auto start = GetTickCount64();
      while (GetTickCount64() - start < 10000) {
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
          if (message.message == WM_APP + 0x75) return message;
          TranslateMessage(&message); DispatchMessageW(&message);
        }
        Sleep(10);
      }
      return MSG{};
    };
    messenger.Call("show", Value(snapshot));
    HWND window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
    pump([&]() { return IsWindowVisible(GetWindow(window, GW_CHILD)) != FALSE; });
    messenger.Call("reclaim");
    check(messenger.answered && messenger.reply == Value(false), "reclaim refuses shown window");
    SendMessageW(window, WM_CLOSE, 0, 0);
    ShowWindow(window, SW_SHOWNOACTIVATE);
    messenger.Call("reclaim");
    check(messenger.reply == Value(false), "visible HWND blocks reclaim even without wanted flag");
    ShowWindow(window, SW_MINIMIZE);
    ShowWindow(window, SW_HIDE);
    check(IsIconic(window) && !IsWindowVisible(window), "fixture has hidden iconic HWND");
    messenger.Call("reclaim");
    check(messenger.answered && messenger.reply == Value(false), "reclaim refuses iconic window");
    ShowWindow(window, SW_RESTORE);
    MONITORINFO monitor{sizeof(monitor)};
    GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
    SetWindowPos(window, nullptr, monitor.rcWork.left + 35, monitor.rcWork.top + 45,
        650, 500, SWP_NOZORDER | SWP_NOACTIVATE);
    RECT saved{}; GetWindowRect(window, &saved);
    const HWND child = GetWindow(window, GW_CHILD);
    SendMessageW(window, WM_CLOSE, 0, 0);
    const int before_prepare_race = messenger.replies["reclaim"];
    messenger.Call("reclaim");
    auto canceled_message = capture_reclaim();
    check(canceled_message.message == WM_APP + 0x75, "capture waits for final epoch decision");
    messenger.Call("prepare");
    if (canceled_message.message == WM_APP + 0x75) DispatchMessageW(&canceled_message);
    pump([&]() { return messenger.replies["reclaim"] > before_prepare_race; });
    check(messenger.reply == Value(false) && IsWindow(window) && IsWindow(child),
          "prepare cancels an in-flight reclaim without destroying its engine");
    messenger.Call("reclaim");
    // Stop between captureIdleState's response and the private reclaim message.
    // Placement must be read only when that final message commits the reclaim.
    MSG reclaim_message = capture_reclaim();
    check(reclaim_message.message == WM_APP + 0x75, "capture stages a deferred reclaim");
    SetWindowPos(window, nullptr, monitor.rcWork.left + 65, monitor.rcWork.top + 75,
        660, 510, SWP_NOZORDER | SWP_NOACTIVATE);
    GetWindowRect(window, &saved);
    if (reclaim_message.message == WM_APP + 0x75) DispatchMessageW(&reclaim_message);
    pump([&]() { return messenger.answered; });
    check(messenger.answered && messenger.reply == Value(true), "hidden reclaim answers after engine teardown");
    check(!IsWindow(window) && !IsWindow(child), "reclaim destroys top-level HWND and engine view HWND");
    messenger.Call("fixtureStatus");
    check(std::get<Map>(messenger.reply).at(Value("engineAlive")) == Value(false), "reclaim releases engine controller");
    snapshot[Value("opening")] = Value(2);
    messenger.Call("show", Value(snapshot));
    window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
    RECT restored{}; GetWindowRect(window, &restored);
    check(IsWindow(window) && IsWindow(GetWindow(window, GW_CHILD)), "show after reclaim recreates HWND and engine");
    check(EqualRect(&saved, &restored), "show after reclaim restores saved position and size");
    pump([&]() { return IsWindowVisible(GetWindow(window, GW_CHILD)) != FALSE; });
    if (messenger.kind == "messages") {
      ShowWindow(window, SW_MAXIMIZE);
      SendMessageW(window, WM_CLOSE, 0, 0);
      messenger.Call("reclaim");
      pump([&]() { return messenger.answered; });
      check(messenger.reply == Value(true), "hidden maximized chat can reclaim");
      snapshot[Value("opening")] = Value(3);
      messenger.Call("show", Value(snapshot));
      window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
      check(IsZoomed(window), "rebuilt chat restores maximized state");
      ShowWindow(window, SW_RESTORE);
      GetWindowRect(window, &restored);
      check(EqualRect(&saved, &restored), "maximized chat also retains normal restore rectangle");
      // The rebuilt engine must be ready before a reclaim can be asked of it.
      pump([&]() { return IsWindowVisible(GetWindow(window, GW_CHILD)) != FALSE; });
    }
    // A retired Dart binding has no timer left; the native lease owns this one.
    messenger.Call("detach");
    SendMessageW(window, WM_TIMER, 0x5347, 0);
    pump([&]() { return !IsWindow(window); });
    check(!IsWindow(window), "detach one-shot releases retired engine");
    messenger.Call("fixtureStatus");
    check(std::get<Map>(messenger.reply).at(Value("engineAlive")) == Value(false),
          "retired timer destroys the engine controller");

    messenger.Call("prepare");
    window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
    messenger.Call("fixturePainted");
    messenger.Call("detach");
    messenger.Call("prepare");
    SendMessageW(window, WM_TIMER, 0x5347, 0);
    // Draining queued messages must not reclaim a newly prepared lease.
    MSG queued{};
    while (PeekMessageW(&queued, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&queued); DispatchMessageW(&queued);
    }
    check(IsWindow(window), "prepare disarms retired timer including queued WM_TIMER");
  }
  {
    // D725: a bounded pump alone cannot interrupt a stuck controller destructor.
    // This watchdog belongs only to this fixture and exits it with a failure.
    const auto stress_start = GetTickCount64();
    const ULONGLONG stress_deadline = stress_start + 55000;
    std::atomic<ULONGLONG> deadline{stress_deadline};
    const HANDLE finished = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    check(finished != nullptr, "stress watchdog event created");
    if (!finished) return 1;
    std::thread watchdog([&]() {
      while (WaitForSingleObject(finished, 5) == WAIT_TIMEOUT) {
        if (GetTickCount64() >= deadline.load()) {
          fprintf(stderr, "FAIL|D725 stress deadline exceeded (blocked native call or teardown)\n");
          fflush(stderr);
          // Skip DLL teardown too: a stuck engine may hold its teardown locks.
          TerminateProcess(GetCurrentProcess(), 1);
          ExitProcess(1);
        }
      }
    });
    const auto arm = [&]() {
      const auto until = GetTickCount64() + 5000;
      deadline.store(until < stress_deadline ? until : stress_deadline);
    };
    const auto pump = [&](const std::function<bool()>& done) {
      while (!done() && GetTickCount64() < deadline.load()) {
        MSG message{};
        while (GetTickCount64() < deadline.load() &&
               PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
          TranslateMessage(&message); DispatchMessageW(&message);
          if (done()) break;
        }
        if (!done()) Sleep(1);
      }
      return done();
    };
    {
      FriendsWindowBridge cycling(owner, &messenger, argv[1], messenger.kind);
      messenger.Call("fixtureNoActivate");
      Map snapshot{{Value("opening"), Value(1)}, {Value("revision"), Value(1)},
                   {Value("frame"), Value(frame)},
                   {Value("view"), Value("{\"state\":\"loading\",\"scope\":\"fixture\",\"targetVersion\":0}")}};
      if (messenger.kind == "messages") snapshot[Value("activityScope")] = Value("fixture");
      struct Resources { DWORD handles = 0, gdi = 0, user = 0; } baseline;
      bool cycles_ok = true;
      int completed = 0;
      for (int round = 1; round <= 20; ++round) {
        printf("D725|show/reclaim round=%d\n", round); fflush(stdout);
        arm();
        snapshot[Value("opening")] = Value(round);
        snapshot[Value("revision")] = Value(round);
        messenger.Call("show", Value(snapshot));
        const bool shown = messenger.answered && messenger.reply == Value(true);
        const HWND window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
        const HWND child = GetWindow(window, GW_CHILD);
        check(shown && window && child, "stress show creates both HWNDs");
        if (!shown || !window || !child) { cycles_ok = false; break; }
        MONITORINFO monitor{sizeof(monitor)};
        GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
        SetWindowPos(window, nullptr, monitor.rcWork.left + 65, monitor.rcWork.top + 75,
            660, 510, SWP_NOZORDER | SWP_NOACTIVATE);
        const bool painted = pump([&]() { return IsWindowVisible(child) != FALSE; });
        check(painted, "stress child paints within bounded wait");
        if (!painted) { cycles_ok = false; break; }
        check(GetForegroundWindow() != window, "stress show never takes the foreground");
        printf("D725|focus round=%d active=%d focusInView=%d\n", round,
            GetActiveWindow() == window ? 1 : 0, IsChild(window, GetFocus()) ? 1 : 0);
        SendMessageW(window, WM_CLOSE, 0, 0);
        check(!IsWindowVisible(window), "stress WM_CLOSE hides frame");
        arm();
        const auto reclaim_start = GetTickCount64();
        messenger.Call("reclaim");
        const bool answered = pump([&]() { return messenger.answered; });
        const auto elapsed = GetTickCount64() - reclaim_start;
        printf("D725|reclaim round=%d elapsedMs=%llu\n", round,
            static_cast<unsigned long long>(elapsed));
        const bool reclaimed = answered && messenger.reply == Value(true);
        check(reclaimed, "stress reclaim answers true");
        check(elapsed <= 5000, "stress reclaim answers within 5000 ms");
        const bool destroyed = !IsWindow(window) && !IsWindow(child);
        check(destroyed, "stress reclaim destroys both HWNDs");
        messenger.Call("fixtureStatus");
        const bool released = std::get<Map>(messenger.reply).at(Value("engineAlive")) == Value(false);
        check(released, "stress reclaim releases engine");
        if (!reclaimed || elapsed > 5000 || !destroyed || !released) {
          cycles_ok = false; break;
        }
        completed = round;
        if (round % 5 == 0) {
          Resources resources;
          const bool counted = GetProcessHandleCount(GetCurrentProcess(), &resources.handles) != FALSE;
          SetLastError(ERROR_SUCCESS);
          resources.gdi = GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS);
          const bool gdi_counted = resources.gdi != 0 || GetLastError() == ERROR_SUCCESS;
          SetLastError(ERROR_SUCCESS);
          resources.user = GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS);
          const bool user_counted = resources.user != 0 || GetLastError() == ERROR_SUCCESS;
          check(counted && gdi_counted && user_counted, "stress resource counters available");
          if (!counted || !gdi_counted || !user_counted) { cycles_ok = false; break; }
          printf("D725|resources round=%d handles=%lu GDI=%lu USER=%lu\n",
              round, resources.handles, resources.gdi, resources.user);
          if (round == 5) baseline = resources;
          if (round == 20) {
            check(resources.handles <= baseline.handles + 64, "stress handles growth from round 5 <= 64");
            check(resources.gdi <= baseline.gdi + 16, "stress GDI growth from round 5 <= 16");
            check(resources.user <= baseline.user + 16, "stress USER growth from round 5 <= 16");
            printf("D725|baseline handles=%lu GDI=%lu USER=%lu\n",
                baseline.handles, baseline.gdi, baseline.user);
          }
        }
      }
      check(completed == 20, "stress completes 20 show/reclaim rounds");
      int retired_completed = 0;
      for (int round = 1; cycles_ok && round <= 10; ++round) {
        printf("D725|prepare/retire round=%d\n", round); fflush(stdout);
        arm();
        messenger.Call("prepare");
        const bool prepared = messenger.answered && messenger.reply == Value(true);
        const HWND window = FindWindowW(L"StarBridge.Flutter.Friends.Fixture", nullptr);
        const HWND child = GetWindow(window, GW_CHILD);
        check(prepared && window && child, "stress retired prepare creates engine");
        if (!prepared || !window || !child) break;
        // Real channel readiness is required for captureIdleState to answer.
        const bool ready = pump([&]() {
          messenger.Call("fixtureStatus");
          return std::get<Map>(messenger.reply).at(Value("dartReady")) == Value(true);
        });
        check(ready, "stress retired engine handshake completes");
        if (!ready) break;
        messenger.Call("fixturePainted");
        arm();
        const auto retire_start = GetTickCount64();
        messenger.Call("detach");
        constexpr UINT_PTR kRetiredTimeout = 0x5347;
        SendMessageW(window, WM_TIMER, kRetiredTimeout, 0);
        const bool destroyed = pump([&]() { return !IsWindow(window) && !IsWindow(child); });
        const auto elapsed = GetTickCount64() - retire_start;
        printf("D725|retire round=%d elapsedMs=%llu\n", round,
            static_cast<unsigned long long>(elapsed));
        check(destroyed, "stress retired timer destroys both HWNDs");
        check(elapsed <= 5000, "stress retired engine released within 5000 ms");
        messenger.Call("fixtureStatus");
        const bool released = std::get<Map>(messenger.reply).at(Value("engineAlive")) == Value(false);
        check(released, "stress retired timer releases engine");
        if (!destroyed || elapsed > 5000 || !released) break;
        retired_completed = round;
      }
      check(retired_completed == 10, "stress completes 10 prepare/retire rounds");
      // Keep teardown protected if a failed round left an engine alive.
      arm();
    }
    SetEvent(finished); watchdog.join(); CloseHandle(finished);
    printf("D725|stress totalMs=%llu\n",
        static_cast<unsigned long long>(GetTickCount64() - stress_start));
  }
  DestroyWindow(owner); CoUninitialize(); return failed ? 1 : 0;
}
