#ifndef RUNNER_MENU_EXTERNAL_BROWSER_H_
#define RUNNER_MENU_EXTERNAL_BROWSER_H_

#include <windows.h>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

// The menu's default-browser small window (D346 option A, 0.7.4).
//
// Red lines: no input injection, no hooks, no game process access. Reads only
// the system http association, starts that browser with --app, and manages the
// ONE top-level window it started. Never reads any window title or content and
// never reads browser profiles, cookies, passwords, bookmarks or history.
//
// Only Microsoft Edge and Google Chrome are supported in 0.7.4; anything else
// reports "unsupported" and the menu falls back to its built-in browser.
//
// All rectangles are physical screen pixels (the runner is PerMonitorV2).
// All methods run on the menu's platform thread.
class MenuExternalBrowser {
 public:
  enum class Phase { none, launching, open, notFound, closed, unsupported };

  struct Frame {
    HWND window = nullptr;
    bool visible = false;
  };

  // Everything that touches the system, replaceable in tests.
  class System {
   public:
    virtual ~System() = default;
    // Executable of the http "open" association; empty when unknown.
    virtual std::wstring HttpExecutable() = 0;
    // Top-level `Chrome_WidgetWin_1` frames whose process image file name
    // equals `image` (case-insensitive). Titles are never read.
    virtual std::vector<Frame> Frames(const std::wstring& image) = 0;
    virtual bool IsFrameOf(HWND window, const std::wstring& image) = 0;
    virtual HWND Root(HWND window) = 0;
    virtual bool Alive(HWND window) = 0;
    // DWM extended frame bounds (no invisible resize borders).
    virtual bool FrameBounds(HWND window, RECT& bounds) = 0;
    // Window rectangle when the window is in its normal (not minimized or
    // maximized) state.
    virtual bool NormalBounds(HWND window, RECT& bounds) = 0;
    virtual bool Launch(const std::wstring& executable, const std::wstring& command_line) = 0;
    // Work area and DPI of the monitor nearest to `near_rect`; with no rect,
    // the monitor showing the menu.
    virtual bool WorkArea(const RECT* near_rect, RECT& work, UINT& dpi) = 0;
    // Restores a maximized/minimized window, moves it to `bounds`, shows it
    // without activation and makes it topmost.
    virtual void Place(HWND window, const RECT& bounds) = 0;
    // Shows without activation and re-asserts topmost, keeping position.
    virtual void Raise(HWND window) = 0;
    // Drops topmost, then hides.
    virtual void Conceal(HWND window) = 0;
    // Drops topmost, then asks the window to close (WM_CLOSE).
    virtual void Close(HWND window) = 0;
    virtual HWND Foreground() = 0;
    virtual uint64_t Now() = 0;
    // Calls `tick` every `interval_ms` until StopTicks; never blocks the UI thread.
    virtual void StartTicks(UINT interval_ms, std::function<void()> tick) = 0;
    virtual void StopTicks() = 0;
  };

  struct Detection {
    bool supported = false;
    std::string browser;  // "edge", "chrome" or ""
  };

  struct Snapshot {
    Phase phase = Phase::none;
    std::string browser;
    std::optional<RECT> bounds;
    HWND window = nullptr;
  };

  static constexpr UINT kPollMs = 150;
  static constexpr uint64_t kLaunchTimeoutMs = 10000;
  static constexpr uint64_t kColdGraceMs = 1500;
  static constexpr LONG kMatchTolerance = 24;
  static constexpr int kDefaultWidth = 820;
  static constexpr int kDefaultHeight = 600;

  // `on_change` runs after the phase or tracked window changes.
  MenuExternalBrowser(std::unique_ptr<System> system, std::function<void()> on_change = nullptr);
  ~MenuExternalBrowser();
  MenuExternalBrowser(const MenuExternalBrowser&) = delete;
  MenuExternalBrowser& operator=(const MenuExternalBrowser&) = delete;

  static bool ValidUrl(const std::wstring& url);
  static bool ValidBounds(const RECT& bounds);
  static std::string BrowserFor(const std::wstring& executable);
  static const char* PhaseName(Phase phase);
  // Clamps `bounds` into `work`, shrinking it when it does not fit.
  static RECT ClampInto(const RECT& bounds, const RECT& work);
  static bool Near(const RECT& a, const RECT& b, LONG tolerance);

  Detection Detect();
  // Returns a stable error code, or nullptr when launching started.
  const char* Open(const std::wstring& url, const std::optional<RECT>& bounds);
  void OnMenuVisible();
  void OnMenuHidden();
  void Close();
  // True for our tracked window (any child of it).
  bool Owns(HWND window);
  // Owns(), or while launching, a new frame of the launched browser that the
  // browser is activating before it is identified.
  bool IsCompanion(HWND window);
  // Re-asserts topmost over the menu after the menu itself was activated.
  void RaiseIfShown();
  Snapshot State() const;
  HWND window() const { return tracked_; }

  // True for the menu's own windows (the menu, its children and dialogs).
  std::function<bool(HWND)> is_menu;
  // The user moved to another application while the menu and our window
  // showed; the owner closes the menu.
  std::function<void()> on_left;

 private:
  void Tick();
  void PollLaunch();
  void UpdateTicks();
  void Adopt(HWND window);
  void Finish(Phase phase);
  RECT TargetRect();
  void Changed();
  std::unique_ptr<System> system_;
  std::function<void()> on_change_;
  Phase phase_ = Phase::none;
  std::string browser_;
  std::wstring image_;
  std::wstring executable_;
  HWND tracked_ = nullptr;
  bool menu_visible_ = false;
  bool ticking_ = false;
  std::optional<RECT> bounds_;   // remembered normal bounds
  RECT expected_{};              // where this launch asked the window to go
  std::vector<HWND> baseline_;   // frames that existed before the launch
  std::vector<HWND> previous_;   // candidates seen at the previous poll
  uint64_t deadline_ = 0;
  uint64_t first_seen_ = 0;      // when the current candidates first appeared
  bool cold_ = false;            // no window of this browser before the launch
};

// Real Win32 system for the menu window `menu`.
std::unique_ptr<MenuExternalBrowser::System> MakeMenuExternalBrowserSystem(HWND menu);

#endif
