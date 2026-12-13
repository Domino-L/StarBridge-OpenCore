#pragma once

#include "main_window_placement.h"
#include "main_window_activation.h"

namespace loading_handoff {
inline bool OwnsForeground(HWND loading, HWND main) {
  const HWND current = GetForegroundWindow();
  return current && (current == main || (loading &&
      (current == loading || GetAncestor(current, GA_ROOTOWNER) == loading)));
}

// The caller supplies the presentation captured by the splash worker. Recheck
// it immediately before activation: a delayed handoff must not steal a game.
// Dismiss is deliberately last, while the foreground grant is still valid.
template <typename Dismiss>
bool Present(HWND main, HWND loading, bool minimized, bool wants_foreground,
             bool restore_maximized, Dismiss dismiss) {
  restore_maximized = main_placement::ShowBackground(
      main, minimized, restore_maximized);
  if (!minimized && wants_foreground && OwnsForeground(loading, main)) {
    if (SetForegroundWindow(main) && GetForegroundWindow() == main) {
      SetActiveWindow(main);
      main_window_activation::FocusView(main, GetWindow(main, GW_CHILD));
    }
  }
  dismiss();
  return restore_maximized;
}
}  // namespace loading_handoff
