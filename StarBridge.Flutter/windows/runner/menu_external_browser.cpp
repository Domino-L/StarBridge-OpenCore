#include "menu_external_browser.h"

#include <dwmapi.h>
#include <tlhelp32.h>
#include <shellscalingapi.h>
#include <shlwapi.h>
#include <algorithm>
#include <cwctype>
#include <unordered_set>

namespace {

std::wstring Lower(std::wstring text) {
  for (auto& c : text) c = static_cast<wchar_t>(std::towlower(c));
  return text;
}

std::wstring FileName(const std::wstring& path) {
  const auto slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

bool StartsWithNoCase(const std::wstring& text, const wchar_t* prefix) {
  const size_t length = wcslen(prefix);
  return text.size() >= length && _wcsnicmp(text.c_str(), prefix, length) == 0;
}

bool Contains(const std::vector<HWND>& list, HWND window) {
  return std::find(list.begin(), list.end(), window) != list.end();
}

LONG Width(const RECT& rect) { return rect.right - rect.left; }
LONG Height(const RECT& rect) { return rect.bottom - rect.top; }

}  // namespace

MenuExternalBrowser::MenuExternalBrowser(std::unique_ptr<System> system, std::function<void()> on_change)
    : system_(std::move(system)), on_change_(std::move(on_change)) {}

MenuExternalBrowser::~MenuExternalBrowser() {
  on_change_ = nullptr;
  on_left = nullptr;
  Close();
}

bool MenuExternalBrowser::ValidUrl(const std::wstring& url) {
  if (url.empty() || url.size() > 4096) return false;
  // No whitespace, control characters or quotes: the URL is one command line
  // argument (`--app=<url>`) and must not be able to start another one.
  for (const wchar_t c : url) {
    if (c < 0x21 || c == L'"' || c == 0x7f) return false;
  }
  size_t start = 0;
  if (StartsWithNoCase(url, L"http://")) start = 7;
  else if (StartsWithNoCase(url, L"https://")) start = 8;
  else return false;
  const size_t end = url.find_first_of(L"/?#", start);
  std::wstring authority = url.substr(start, end == std::wstring::npos ? std::wstring::npos : end - start);
  const auto at = authority.find_last_of(L'@');
  if (at != std::wstring::npos) authority = authority.substr(at + 1);
  std::wstring host;
  if (!authority.empty() && authority[0] == L'[') {
    const auto close = authority.find(L']');
    if (close == std::wstring::npos) return false;
    host = authority.substr(1, close - 1);
  } else {
    host = authority.substr(0, authority.find(L':'));
  }
  return !host.empty();
}

bool MenuExternalBrowser::ValidBounds(const RECT& bounds) {
  const LONG width = Width(bounds), height = Height(bounds);
  return bounds.left >= -32768 && bounds.left <= 32768 && bounds.top >= -32768 && bounds.top <= 32768 &&
      width >= 200 && width <= 16384 && height >= 200 && height <= 16384;
}

std::string MenuExternalBrowser::BrowserFor(const std::wstring& executable) {
  const auto name = Lower(FileName(executable));
  if (name == L"msedge.exe") return "edge";
  if (name == L"chrome.exe") return "chrome";
  return "";
}

const char* MenuExternalBrowser::PhaseName(Phase phase) {
  switch (phase) {
    case Phase::launching: return "launching";
    case Phase::open: return "open";
    case Phase::notFound: return "notFound";
    case Phase::closed: return "closed";
    case Phase::unsupported: return "unsupported";
    case Phase::none: break;
  }
  return "none";
}

RECT MenuExternalBrowser::ClampInto(const RECT& bounds, const RECT& work) {
  const LONG width = (std::min)(Width(bounds), Width(work));
  const LONG height = (std::min)(Height(bounds), Height(work));
  const LONG left = (std::max)(work.left, (std::min)(bounds.left, work.right - width));
  const LONG top = (std::max)(work.top, (std::min)(bounds.top, work.bottom - height));
  return RECT{left, top, left + width, top + height};
}

bool MenuExternalBrowser::Near(const RECT& a, const RECT& b, LONG tolerance) {
  return std::abs(a.left - b.left) <= tolerance && std::abs(a.top - b.top) <= tolerance &&
      std::abs(a.right - b.right) <= tolerance && std::abs(a.bottom - b.bottom) <= tolerance;
}

MenuExternalBrowser::Detection MenuExternalBrowser::Detect() {
  // Read-only: the browser in use only changes when Open commits it, so a
  // default-browser change never retargets an open small window.
  Detection result;
  result.browser = BrowserFor(system_->HttpExecutable());
  result.supported = !result.browser.empty();
  return result;
}

RECT MenuExternalBrowser::TargetRect() {
  RECT work{};
  UINT dpi = 96;
  if (bounds_) {
    return system_->WorkArea(&*bounds_, work, dpi) ? ClampInto(*bounds_, work) : *bounds_;
  }
  if (!system_->WorkArea(nullptr, work, dpi)) return RECT{100, 100, 100 + kDefaultWidth, 100 + kDefaultHeight};
  const LONG width = MulDiv(kDefaultWidth, dpi, 96), height = MulDiv(kDefaultHeight, dpi, 96);
  // Centre-right of the menu's monitor, so the menu's own panels stay visible.
  const LONG left = work.left + (Width(work) - width) * 2 / 3;
  const LONG top = work.top + (Height(work) - height) / 2;
  return ClampInto(RECT{left, top, left + width, top + height}, work);
}

const char* MenuExternalBrowser::Open(const std::wstring& url, const std::optional<RECT>& bounds) {
  if (!ValidUrl(url)) return "menuExternalBrowser.invalid_url";
  if (bounds && !ValidBounds(*bounds)) return "menuExternalBrowser.invalid";
  // A second launch while one is pending could leave its late window unmanaged.
  if (phase_ == Phase::launching) return "menuExternalBrowser.busy";
  const auto executable = system_->HttpExecutable();
  if (BrowserFor(executable).empty()) {
    if (!tracked_) Finish(Phase::unsupported);
    return "menuExternalBrowser.unsupported";
  }
  if (bounds) {
    bounds_ = bounds;
  } else if (tracked_ && system_->Alive(tracked_)) {
    RECT current{};
    if (system_->NormalBounds(tracked_, current) && ValidBounds(current)) bounds_ = current;
  }
  // One small window at a time: the old one closes, the new one opens in its place.
  if (tracked_ && system_->Alive(tracked_)) system_->Close(tracked_);
  tracked_ = nullptr;
  // The full path never leaves this class; Dart only sees "edge"/"chrome".
  executable_ = executable;
  image_ = Lower(FileName(executable));
  browser_ = BrowserFor(executable);
  expected_ = TargetRect();
  RECT work{};
  UINT dpi = 96;
  if (!system_->WorkArea(&expected_, work, dpi) || dpi == 0) dpi = 96;
  baseline_.clear();
  for (const auto& frame : system_->Frames(image_)) baseline_.push_back(frame.window);
  cold_ = baseline_.empty();
  previous_.clear();
  first_seen_ = 0;
  // Chromium reads these switches in DIPs. They are only a hint: a remembered
  // --app placement may win, so the window is moved again once identified.
  // No --user-data-dir: the user's own browser profile and sign-ins are used.
  const auto dip = [dpi](LONG value) { return MulDiv(value, 96, static_cast<int>(dpi)); };
  const std::wstring command = L"\"" + executable_ + L"\" --app=" + url +
      L" --window-position=" + std::to_wstring(dip(expected_.left)) + L"," + std::to_wstring(dip(expected_.top)) +
      L" --window-size=" + std::to_wstring(dip(Width(expected_))) + L"," + std::to_wstring(dip(Height(expected_)));
  menu_visible_ = true;
  if (!system_->Launch(executable_, command)) {
    Finish(Phase::notFound);
    return "menuExternalBrowser.launch_failed";
  }
  phase_ = Phase::launching;
  deadline_ = system_->Now() + kLaunchTimeoutMs;
  UpdateTicks();
  Changed();
  return nullptr;
}

void MenuExternalBrowser::UpdateTicks() {
  // Poll while launching, and while our window shows with the menu (to see
  // the user leave for another application or close the window).
  const bool wanted = phase_ == Phase::launching || (tracked_ && menu_visible_);
  if (wanted && !ticking_) {
    ticking_ = true;
    system_->StartTicks(kPollMs, [this]() { Tick(); });
  } else if (!wanted && ticking_) {
    ticking_ = false;
    system_->StopTicks();
  }
}

void MenuExternalBrowser::Tick() {
  if (phase_ == Phase::launching) PollLaunch();
  if (tracked_ && !system_->Alive(tracked_)) {
    // The user closed it: let go.
    tracked_ = nullptr;
    phase_ = Phase::closed;
    Changed();
  }
  if (menu_visible_ && (phase_ == Phase::launching || tracked_)) {
    // From the small window the menu receives no deactivation when the user
    // switches to another application; close the menu here instead.
    const HWND foreground = system_->Foreground();
    if (foreground && !IsCompanion(foreground) && !(is_menu && is_menu(foreground)) && on_left) {
      auto left = on_left;
      left();
    }
  }
  UpdateTicks();
}

void MenuExternalBrowser::PollLaunch() {
  // Edge and Chrome often hand a new window to an already running process, so
  // the window is found by "new frame of this browser", never by launched PID.
  std::vector<HWND> candidates;
  for (const auto& frame : system_->Frames(image_)) {
    if (frame.visible && !Contains(baseline_, frame.window)) candidates.push_back(frame.window);
  }
  std::sort(candidates.begin(), candidates.end());
  const uint64_t now = system_->Now();
  if (candidates.empty()) first_seen_ = 0;
  else if (!first_seen_) first_seen_ = now;
  if (!candidates.empty() && candidates == previous_) {
    std::vector<HWND> matching;
    for (const HWND candidate : candidates) {
      RECT frame{};
      if (system_->FrameBounds(candidate, frame) && Near(frame, expected_, kMatchTolerance)) {
        matching.push_back(candidate);
      }
    }
    if (candidates.size() == 1) {
      // A cold start may first show another browser window (restored session,
      // profile picker). Accept a lone window at once only where it was asked
      // to go or when the browser was already running; otherwise wait a grace.
      if (!matching.empty() || !cold_ || now >= first_seen_ + kColdGraceMs) {
        Adopt(candidates.front());
        return;
      }
    } else {
      if (matching.size() == 1) Adopt(matching.front());
      else Finish(Phase::notFound);  // Ambiguous: touch no window at all.
      return;
    }
  }
  previous_ = std::move(candidates);
  if (now >= deadline_) Finish(Phase::notFound);
}

void MenuExternalBrowser::Adopt(HWND window) {
  baseline_.clear();
  previous_.clear();
  tracked_ = window;
  phase_ = Phase::open;
  if (menu_visible_) system_->Place(window, expected_);
  else system_->Conceal(window);
  UpdateTicks();
  Changed();
}

void MenuExternalBrowser::Finish(Phase phase) {
  baseline_.clear();
  previous_.clear();
  const bool changed = phase_ != phase;
  phase_ = phase;
  UpdateTicks();
  if (changed) Changed();
}

void MenuExternalBrowser::OnMenuVisible() {
  menu_visible_ = true;
  if (tracked_) {
    if (!system_->Alive(tracked_)) {
      // The user closed it while the menu was hidden: let go.
      tracked_ = nullptr;
      Finish(Phase::closed);
      return;
    }
    system_->Place(tracked_, TargetRect());
  }
  UpdateTicks();
}

void MenuExternalBrowser::OnMenuHidden() {
  menu_visible_ = false;
  if (tracked_) {
    if (!system_->Alive(tracked_)) {
      tracked_ = nullptr;
      Finish(Phase::closed);
      return;
    }
    RECT current{};
    // A maximized or minimized window keeps the last normal bounds.
    if (system_->NormalBounds(tracked_, current) && ValidBounds(current)) bounds_ = current;
    system_->Conceal(tracked_);
    Changed();
  }
  UpdateTicks();
}

void MenuExternalBrowser::Close() {
  baseline_.clear();
  previous_.clear();
  const bool had = tracked_ != nullptr || phase_ == Phase::launching || phase_ == Phase::open;
  if (tracked_ && system_->Alive(tracked_)) system_->Close(tracked_);
  tracked_ = nullptr;
  menu_visible_ = false;
  if (phase_ == Phase::launching || phase_ == Phase::open) phase_ = Phase::none;
  UpdateTicks();
  if (had) Changed();
}

bool MenuExternalBrowser::Owns(HWND window) {
  return tracked_ && window && system_->Root(window) == tracked_;
}

bool MenuExternalBrowser::IsCompanion(HWND window) {
  if (Owns(window)) return true;
  if (phase_ != Phase::launching || !window || image_.empty()) return false;
  const HWND root = system_->Root(window);
  return root && !Contains(baseline_, root) && system_->IsFrameOf(root, image_);
}

void MenuExternalBrowser::RaiseIfShown() {
  if (tracked_ && menu_visible_ && system_->Alive(tracked_)) system_->Raise(tracked_);
}

MenuExternalBrowser::Snapshot MenuExternalBrowser::State() const {
  return Snapshot{phase_, browser_, bounds_, tracked_};
}

void MenuExternalBrowser::Changed() {
  if (on_change_) on_change_();
}

// ---------------------------------------------------------------------------
// Win32 system

namespace {

constexpr wchar_t kTickClass[] = L"StarBridgeMenuExternalBrowserTicks";
constexpr UINT_PTR kTickTimer = 1;
constexpr wchar_t kFrameClass[] = L"Chrome_WidgetWin_1";

class Win32System final : public MenuExternalBrowser::System {
 public:
  explicit Win32System(HWND menu) : menu_(menu) {}
  ~Win32System() override {
    StopTicks();
    if (ticks_) DestroyWindow(ticks_);
  }

  std::wstring HttpExecutable() override {
    wchar_t path[MAX_PATH * 2]{};
    DWORD size = static_cast<DWORD>(std::size(path));
    if (FAILED(AssocQueryStringW(ASSOCF_NONE, ASSOCSTR_EXECUTABLE, L"http", L"open", path, &size))) return L"";
    return path;
  }

  std::vector<MenuExternalBrowser::Frame> Frames(const std::wstring& image) override {
    struct Context {
      std::unordered_set<DWORD> pids;
      std::vector<MenuExternalBrowser::Frame> frames;
    } context{ProcessesNamed(image), {}};
    if (context.pids.empty()) return {};
    EnumWindows([](HWND window, LPARAM raw) -> BOOL {
      auto& context = *reinterpret_cast<Context*>(raw);
      if (!IsCandidate(window)) return TRUE;
      DWORD pid = 0;
      GetWindowThreadProcessId(window, &pid);
      if (context.pids.count(pid)) context.frames.push_back({window, Visible(window)});
      return TRUE;
    }, reinterpret_cast<LPARAM>(&context));
    return context.frames;
  }

  bool IsFrameOf(HWND window, const std::wstring& image) override {
    if (!window || !IsCandidate(window)) return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    return pid && ProcessesNamed(image).count(pid) != 0;
  }

  HWND Root(HWND window) override { return window ? GetAncestor(window, GA_ROOTOWNER) : nullptr; }
  bool Alive(HWND window) override { return window && IsWindow(window); }

  bool FrameBounds(HWND window, RECT& bounds) override {
    return SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds)));
  }

  bool NormalBounds(HWND window, RECT& bounds) override {
    if (!IsWindow(window) || IsIconic(window) || IsZoomed(window)) return false;
    return GetWindowRect(window, &bounds) != FALSE;
  }

  bool Launch(const std::wstring& executable, const std::wstring& command_line) override {
    std::wstring mutable_line = command_line;
    STARTUPINFOW startup{sizeof(startup)};
    PROCESS_INFORMATION process{};
    if (!CreateProcessW(executable.c_str(), mutable_line.data(), nullptr, nullptr, FALSE, 0, nullptr,
            nullptr, &startup, &process)) return false;
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    return true;
  }

  bool WorkArea(const RECT* near_rect, RECT& work, UINT& dpi) override {
    const HMONITOR monitor = near_rect ? MonitorFromRect(near_rect, MONITOR_DEFAULTTONEAREST)
        : MonitorFromWindow(menu_, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO info{sizeof(info)};
    if (!monitor || !GetMonitorInfoW(monitor, &info)) return false;
    UINT x = 96, y = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y)) || x == 0) x = 96;
    work = info.rcWork;
    dpi = x;
    return true;
  }

  void Place(HWND window, const RECT& bounds) override {
    if (!IsWindow(window)) return;
    // Restore a maximized/minimized window to normal; asynchronous like
    // everything else here, so a busy browser thread never blocks the menu.
    if (IsIconic(window) || IsZoomed(window)) ShowWindowAsync(window, SW_RESTORE);
    // Asynchronous: a busy browser thread never blocks the menu.
    SetWindowPos(window, HWND_TOPMOST, bounds.left, bounds.top, bounds.right - bounds.left,
        bounds.bottom - bounds.top, SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_ASYNCWINDOWPOS);
  }

  void Raise(HWND window) override {
    if (!IsWindow(window)) return;
    SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_ASYNCWINDOWPOS);
  }

  void Conceal(HWND window) override {
    if (!IsWindow(window)) return;
    SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
    ShowWindowAsync(window, SW_HIDE);
  }

  void Close(HWND window) override {
    if (!IsWindow(window)) return;
    // Drop topmost first: a page that refuses to close ("leave site?") must
    // not stay above the game unmanaged.
    SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
    PostMessageW(window, WM_CLOSE, 0, 0);
  }

  HWND Foreground() override { return GetForegroundWindow(); }

  uint64_t Now() override { return GetTickCount64(); }

  void StartTicks(UINT interval_ms, std::function<void()> tick) override {
    tick_ = std::move(tick);
    if (!EnsureTickWindow() || !SetTimer(ticks_, kTickTimer, interval_ms, nullptr)) tick_ = nullptr;
  }

  void StopTicks() override {
    if (ticks_) KillTimer(ticks_, kTickTimer);
    tick_ = nullptr;
  }

 private:
  static bool IsCandidate(HWND window) {
    wchar_t name[32]{};
    if (!GetClassNameW(window, name, static_cast<int>(std::size(name))) || wcscmp(name, kFrameClass) != 0) {
      return false;
    }
    // Top-level browser frames only: no owned popups, menus or tooltips.
    const auto style = GetWindowLongPtrW(window, GWL_STYLE);
    const auto ex_style = GetWindowLongPtrW(window, GWL_EXSTYLE);
    return !GetWindow(window, GW_OWNER) && !(style & WS_CHILD) && !(ex_style & WS_EX_TOOLWINDOW);
  }

  static bool Visible(HWND window) {
    if (!IsWindowVisible(window) || IsIconic(window)) return false;
    DWORD cloaked = 0;
    return FAILED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) || cloaked == 0;
  }

  // Process IDs by image file name from one process list snapshot; no
  // process is ever opened (same approach as the game check).
  static std::unordered_set<DWORD> ProcessesNamed(const std::wstring& image) {
    std::unordered_set<DWORD> pids;
    if (image.empty()) return pids;
    const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return pids;
    PROCESSENTRY32W entry{};
    entry.dwSize = sizeof(entry);
    for (BOOL more = Process32FirstW(snapshot, &entry); more; more = Process32NextW(snapshot, &entry)) {
      if (Lower(entry.szExeFile) == image) pids.insert(entry.th32ProcessID);
    }
    CloseHandle(snapshot);
    return pids;
  }

  bool EnsureTickWindow() {
    if (ticks_) return true;
    WNDCLASSW cls{};
    cls.lpfnWndProc = TickProc;
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpszClassName = kTickClass;
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
    ticks_ = CreateWindowExW(0, kTickClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, cls.hInstance, nullptr);
    if (!ticks_) return false;
    SetWindowLongPtrW(ticks_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    return true;
  }

  static LRESULT CALLBACK TickProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_TIMER && wparam == kTickTimer) {
      auto* self = reinterpret_cast<Win32System*>(GetWindowLongPtrW(window, GWLP_USERDATA));
      if (self && self->tick_) {
        auto tick = self->tick_;  // The tick may stop or restart the timer.
        tick();
      }
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  HWND menu_ = nullptr;
  HWND ticks_ = nullptr;
  std::function<void()> tick_;
};

}  // namespace

std::unique_ptr<MenuExternalBrowser::System> MakeMenuExternalBrowserSystem(HWND menu) {
  return std::make_unique<Win32System>(menu);
}
