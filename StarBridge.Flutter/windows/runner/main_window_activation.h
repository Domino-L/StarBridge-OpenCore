#pragma once

#include "window_open_diagnostics.h"
#include <optional>

namespace main_window_activation {
inline void FocusView(HWND main, HWND flutter_view) {
  // Never focus the main window after the user has switched to a game.
  if (flutter_view && GetForegroundWindow() == main &&
      GetActiveWindow() == main)
    SetFocus(flutter_view);
}

class FirstInput {
 public:
  void Observe(HWND main, UINT message, WPARAM /*wparam*/) {
    if (sent_) return;
    if (message == WM_ACTIVATE && !activated_)
      activated_ = window_open_diagnostics::SinceStartMs();
    if (message == WM_MOUSEACTIVATE && !mouse_down_)
      before_click_ = GetForegroundWindow() == main && GetActiveWindow() == main;
    if (!mouse_down_ && (message == WM_LBUTTONDOWN || message == WM_RBUTTONDOWN ||
                        message == WM_MBUTTONDOWN || message == WM_XBUTTONDOWN ||
                        message == WM_NCLBUTTONDOWN)) {
      mouse_down_ = window_open_diagnostics::SinceStartMs();
      mouse_active_ = before_click_.value_or(
          GetForegroundWindow() == main && GetActiveWindow() == main);
    }
  }

  std::optional<flutter::EncodableMap> Take() {
    if (sent_ || !mouse_down_) return {};
    sent_ = true;
    using V = flutter::EncodableValue;
    return flutter::EncodableMap{
        {V("firstActivateMs"), activated_ ? V(*activated_) : V()},
        {V("firstMouseDownMs"), V(*mouse_down_)},
        {V("firstMouseDownActive"), V(mouse_active_)}};
  }

 private:
  std::optional<int64_t> activated_, mouse_down_;
  std::optional<bool> before_click_;
  bool mouse_active_ = false, sent_ = false;
};

// Applied to both HWNDs before the engine/plugins: activation must not eat
// the mouse-down that started it. Windows still performs normal activation.
inline std::optional<LRESULT> ActivationClick(UINT message) {
  if (message == WM_MOUSEACTIVATE) return MA_ACTIVATE;
  return {};
}
}  // namespace main_window_activation
