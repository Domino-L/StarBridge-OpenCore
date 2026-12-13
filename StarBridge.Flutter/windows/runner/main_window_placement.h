#pragma once

#include "loading_window_record.h"

#include <algorithm>
#include <array>
#include <charconv>

namespace main_placement {
inline constexpr wchar_t kFile[] = L"main-window.txt";

struct Placement {
  RECT bounds;  // Screen coordinates, in physical pixels.
  bool maximized;
};

inline std::optional<Placement> Parse(std::string_view text) {
  constexpr std::array<std::string_view, 6> keys{
      "schema", "left", "top", "right", "bottom", "maximized"};
  std::array<long, 6> numbers{};
  std::array<bool, 6> seen{};
  if (!loading_record::VisitFields(text, [&](auto key, auto value) {
        const auto found = std::find(keys.begin(), keys.end(), key);
        if (found == keys.end()) return true;
        const auto index = static_cast<size_t>(found - keys.begin());
        if (seen[index]) return false;
        seen[index] = true;
        const auto end = value.data() + value.size();
        const auto parsed = std::from_chars(value.data(), end, numbers[index]);
        return parsed.ec == std::errc{} && parsed.ptr == end &&
               numbers[index] >= -1000000 && numbers[index] <= 1000000;
      }) || !std::all_of(seen.begin(), seen.end(), [](bool v) { return v; }) ||
      numbers[0] != 1 || numbers[1] >= numbers[3] || numbers[2] >= numbers[4] ||
      (numbers[5] != 0 && numbers[5] != 1)) return {};
  return Placement{{numbers[1], numbers[2], numbers[3], numbers[4]}, numbers[5] != 0};
}

inline RECT FitToWorkArea(RECT bounds, RECT work) {
  const LONG width = std::min(bounds.right - bounds.left, work.right - work.left);
  const LONG height = std::min(bounds.bottom - bounds.top, work.bottom - work.top);
  const LONG x = std::clamp(bounds.left, work.left, work.right - width);
  const LONG y = std::clamp(bounds.top, work.top, work.bottom - height);
  return {x, y, x + width, y + height};
}

inline RECT VisibleBounds(RECT bounds) {
  RECT intersection{};
  const auto monitor = MonitorFromRect(&bounds, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{sizeof(info)};
  if (!GetMonitorInfoW(monitor, &info)) return bounds;
  if (IntersectRect(&intersection, &bounds, &info.rcWork) &&
      intersection.right - intersection.left >= 64 &&
      intersection.bottom - intersection.top >= 40 &&
      bounds.top >= info.rcWork.top) return bounds;
  return FitToWorkArea(bounds, info.rcWork);
}

inline std::optional<Placement> Read() {
  auto placement = Parse(loading_record::Read(kFile));
  if (placement) placement->bounds = VisibleBounds(placement->bounds);
  return placement;
}

// Apply the maximize state and retain rcNormalPosition in one operation.
// A disabled window cannot take focus during the placement call.
inline bool ShowBackground(HWND window, bool minimized, bool restore_maximized) {
  if (!restore_maximized) {
    ShowWindow(window, minimized ? SW_SHOWMINNOACTIVE : SW_SHOWNOACTIVATE);
    return false;
  }
  WINDOWPLACEMENT placement{sizeof(placement)};
  if (!GetWindowPlacement(window, &placement)) {
    ShowWindow(window, minimized ? SW_SHOWMINNOACTIVE : SW_SHOWNOACTIVATE);
    return true;
  }
  const bool was_enabled = IsWindowEnabled(window) != FALSE;
  if (was_enabled) EnableWindow(window, FALSE);
  placement.showCmd = minimized ? SW_SHOWMINIMIZED : SW_SHOWMAXIMIZED;
  if (minimized) placement.flags |= WPF_RESTORETOMAXIMIZED;
  const bool placed = SetWindowPlacement(window, &placement) != FALSE;
  if (was_enabled) EnableWindow(window, TRUE);
  if (!placed) ShowWindow(window, minimized ? SW_SHOWMINNOACTIVE : SW_SHOWNOACTIVATE);
  return !placed || minimized;
}

inline void Save(HWND window, bool restore_maximized = false) {
  WINDOWPLACEMENT placement{sizeof(placement)};
  MONITORINFO monitor{sizeof(monitor)};
  if (!GetWindowPlacement(window, &placement) ||
      !GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) return;
  RECT bounds = placement.rcNormalPosition;
  OffsetRect(&bounds, monitor.rcWork.left - monitor.rcMonitor.left,
                      monitor.rcWork.top - monitor.rcMonitor.top);
  const bool maximized = restore_maximized || IsZoomed(window) ||
      (IsIconic(window) && (placement.flags & WPF_RESTORETOMAXIMIZED));
  loading_record::Write(kFile, "schema=1\nleft=" + std::to_string(bounds.left) +
      "\ntop=" + std::to_string(bounds.top) + "\nright=" +
      std::to_string(bounds.right) + "\nbottom=" + std::to_string(bounds.bottom) +
      "\nmaximized=" + (maximized ? "1\n" : "0\n"));
}
}  // namespace main_placement
