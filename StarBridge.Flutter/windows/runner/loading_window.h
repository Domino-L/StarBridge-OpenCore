#pragma once

#include "loading_window_text.h"
#include "main_window_placement.h"

#include <functional>
#include <memory>
#include <cstdint>
#include <utility>

namespace loading_ui {
inline constexpr wchar_t kWindowClass[] = L"StarBridge.Flutter.LoadingWindow.v1";
inline constexpr wchar_t kActivationMessage[] = L"StarBridge.Flutter.ActivateInstance.v1";
inline constexpr UINT kRetryRequested = WM_APP + 0x97;
inline constexpr UINT kExitRequested = WM_APP + 0x98;
inline constexpr UINT kRenderingUnavailable = WM_APP + 0x99;
inline constexpr UINT kHandoffReady = WM_APP + 0x9a;
inline constexpr WPARAM kHandoffForeground = 1;
inline constexpr WPARAM kHandoffMinimized = 2;
// A sizing frame enables Aero Snap even when SC_MAXIMIZE is suppressed.
inline constexpr DWORD kWindowStyle = WS_POPUP | WS_SYSMENU | WS_MINIMIZEBOX;
inline SIZE FixedWindowSize(UINT dpi) {
  if (!dpi) dpi = 96;
  return {MulDiv(360, dpi, 96), MulDiv(400, dpi, 96)};
}

// The saved record is a language hint. Only configure has current behavior.
inline bool WaitForStartupPreferences(bool enabled, bool startup_launch) {
  return enabled && startup_launch;
}

class StartupOpenRequest {
 public:
  void Remember() { pending_ = true; }
  bool pending() const { return pending_; }
  bool Take() { return std::exchange(pending_, false); }
  bool StartInTray(bool start_minimized) const {
    return start_minimized && !pending_;
  }

 private:
  bool pending_ = false;
};

enum class Phase {
  connecting, preferences, account, content, ready,
  host_unavailable, preferences_unavailable, complete,
};

struct Progress {
  Phase phase = Phase::connecting;
  Language language = Language::en;
  std::optional<int> retry_seconds;
  bool details_available = false;
  bool shell_frame_requested = false;
  std::wstring details, diagnostics, log_folder;
};

const Scene* ChooseScene();
std::filesystem::path Assets();
bool IsLogFolder(const std::wstring& path);
std::wstring DataDirectory();

class Window {
 public:
  Window(ULONGLONG launched, Language language, const Scene* scene,
         std::optional<main_placement::Placement> placement);
  ~Window();
  bool Show();
  bool active() const;
  HWND handle() const;
  Language language() const;
  bool exit_requested() const;
  std::optional<int64_t> first_paint_ms() const;
  int64_t elapsed_ms() const;
  void Activate();
  void Update(Progress progress);
  void PrepareHandoff(HWND target);
  void Dismiss();
  void Cancel();
  void SetActionTarget(HWND target);
 private:
  friend struct SplashTestPeer;
  class Impl;
  class Worker;
  std::unique_ptr<Worker> worker_;
};

#ifndef NDEBUG
std::optional<int> RenderRequestedPreviews();
#endif
}  // namespace loading_ui
