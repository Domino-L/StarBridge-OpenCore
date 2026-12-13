#ifndef RUNNER_TRAY_ICON_STATUS_H_
#define RUNNER_TRAY_ICON_STATUS_H_

#include "tray_panel_rect.h"

#include <cstdint>
#include <optional>
#include <string>

struct TrayIconStatus {
  TrayDot dot = TrayDot::kNone;
  bool quiet_active = false;
  std::string quiet_tooltip;
  // The quick card is open: the shell tooltip would sit over (and be clipped
  // by) the card, so the icon carries no tooltip until the card hides.
  bool card_open = false;

  bool operator==(const TrayIconStatus& other) const noexcept {
    return dot == other.dot && quiet_active == other.quiet_active &&
           quiet_tooltip == other.quiet_tooltip && card_open == other.card_open;
  }
};

// UTF-8 text for the notify icon's szTip. Empty while the quick card is open.
inline std::string TrayTooltipUtf8(const TrayIconStatus& status) {
  if (status.card_open) return std::string();
  if (status.quiet_active && !status.quiet_tooltip.empty() &&
      status.quiet_tooltip.find('\0') == std::string::npos) {
    return status.quiet_tooltip;
  }
  return "SCM "
         "\xE6\x98\x9F\xE6\xB5\xB7\xE8\x88\xB0\xE6\xA1\xA5";
}

inline TrayIconStatus ResolveTrayIconStatus(std::string_view dot,
                                           const bool* quiet_active,
                                           std::string_view quiet_tooltip) {
  const bool active = quiet_active && *quiet_active;
  return {ParseTrayDot(dot), active,
          active ? std::string(quiet_tooltip) : std::string()};
}

// Opaque ARGB fills from the tray preview, chosen for the taskbar surface.
constexpr std::optional<std::uint32_t> TrayDotColor(
    TrayDot dot, bool light_taskbar) noexcept {
  switch (dot) {
    case TrayDot::kInGame:
      return light_taskbar ? 0xFF13734F : 0xFF3ED59A;
    case TrayDot::kOnline:
      return light_taskbar ? 0xFF176AA3 : 0xFF53B7FF;
    case TrayDot::kOffline:
      return light_taskbar ? 0xFF66757D : 0xFF7A8790;
    case TrayDot::kNone:
      return std::nullopt;
  }
  return std::nullopt;
}

// Whole-pixel dot size for an icon of this size (bottom-right square).
int TrayDotDiameter(int width, int height) noexcept;

// Returns a separately owned HICON, or nullptr when the caller should use
// the base icon directly. Never takes ownership of the base. Pixels outside
// the dot and quiet-mark squares keep their exact colour and alpha.
HICON CreateTrayStatusIcon(HICON base, TrayDot dot, bool light_taskbar,
                           bool quiet = false) noexcept;

#endif  // RUNNER_TRAY_ICON_STATUS_H_
