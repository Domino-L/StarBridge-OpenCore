#pragma once

#include <windows.h>
#include <flutter/encodable_value.h>
#include <cstdint>

namespace window_open_diagnostics {
// Process creation time, rounded to 100 ms; no executable paths or identifiers.
inline int64_t SinceStartMs() {
  FILETIME created{}, exited{}, kernel{}, user{}, now{};
  if (!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user))
    return 0;
  GetSystemTimeAsFileTime(&now);
  ULARGE_INTEGER start{}, end{};
  start.LowPart = created.dwLowDateTime; start.HighPart = created.dwHighDateTime;
  end.LowPart = now.dwLowDateTime; end.HighPart = now.dwHighDateTime;
  return end.QuadPart < start.QuadPart ? 0 :
      static_cast<int64_t>((end.QuadPart - start.QuadPart) / 1000000) * 100;
}

inline flutter::EncodableMap Read(HWND window, HWND owner) {
  using V = flutter::EncodableValue;
  RECT rect{};
  const bool intersects = window && GetWindowRect(window, &rect) &&
      MonitorFromRect(&rect, MONITOR_DEFAULTTONULL) != nullptr;
  const HWND current = GetForegroundWindow();
  return {{V("visible"), V(window && IsWindowVisible(window) != FALSE)},
          {V("iconic"), V(window && IsIconic(window) != FALSE)},
          {V("foreground"), V(window && current == window)},
          {V("rectIntersectsMonitor"), V(intersects)},
          {V("ownerVisible"), V(owner && IsWindowVisible(owner) != FALSE)},
          {V("ownerForeground"), V(owner && current == owner)}};
}
}  // namespace window_open_diagnostics
