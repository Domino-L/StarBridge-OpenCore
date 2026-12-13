#ifndef STARBRIDGE_TRAY_PANEL_RECT_H_
#define STARBRIDGE_TRAY_PANEL_RECT_H_
#include <windows.h>

#include <algorithm>
#include <string_view>

// 0.7.4 TODO 24 step 2: pure placement and status helpers for the tray quick
// card. No window, monitor or shell calls here, so they can be tested alone.

// Confirmed own status for the tray icon dot. kNone draws no dot: an unknown
// state is never guessed. Invisible is reported as offline by the Dart side,
// so the dot cannot tell invisible from offline.
enum class TrayDot { kNone, kInGame, kOnline, kOffline };

inline TrayDot ParseTrayDot(std::string_view value) noexcept {
  if (value == "inGame") return TrayDot::kInGame;
  if (value == "online") return TrayDot::kOnline;
  if (value == "offline") return TrayDot::kOffline;
  return TrayDot::kNone;
}

// Places a panel of `size` physical pixels inside the monitor work area.
// With the notify icon rectangle, the panel opens from the taskbar edge the
// icon sits on (bottom, top, left or right of the work area) and lines up
// with the icon; an icon inside the work area (overflow flyout, auto-hidden
// taskbar) opens just above it. Without the icon rectangle (shell call failed)
// it keeps the earlier cursor rule: up and to the left of `anchor`.
inline RECT TrayPanelRect(const RECT* icon, POINT anchor, RECT work,
                          SIZE size) noexcept {
  const LONG work_width = std::max<LONG>(0, work.right - work.left);
  const LONG work_height = std::max<LONG>(0, work.bottom - work.top);
  const LONG width = std::clamp<LONG>(size.cx, 0, work_width);
  const LONG height = std::clamp<LONG>(size.cy, 0, work_height);
  LONG x = anchor.x - width;
  LONG y = anchor.y - height;
  if (icon) {
    if (icon->top >= work.bottom) {          // taskbar at the bottom
      x = icon->right - width;
      y = work.bottom - height;
    } else if (icon->bottom <= work.top) {   // taskbar at the top
      x = icon->right - width;
      y = work.top;
    } else if (icon->right <= work.left) {   // taskbar on the left
      x = work.left;
      y = icon->bottom - height;
    } else if (icon->left >= work.right) {   // taskbar on the right
      x = work.right - width;
      y = icon->bottom - height;
    } else {                                 // inside the work area
      x = icon->right - width;
      y = icon->top - height;
    }
  }
  x = std::clamp<LONG>(x, work.left, work.right - width);
  y = std::clamp<LONG>(y, work.top, work.bottom - height);
  return RECT{x, y, x + width, y + height};
}
#endif
