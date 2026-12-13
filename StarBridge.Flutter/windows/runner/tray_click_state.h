#ifndef RUNNER_TRAY_CLICK_STATE_H_
#define RUNNER_TRAY_CLICK_STATE_H_

#include <cstdint>
#include <optional>
#include <string_view>

enum class TrayLeftClick { kMainWindow, kQuickCard };
enum class TrayClickEvent { kLeftDown, kLeftUp, kLeftDoubleClick, kRightUp, kMenu };
enum class TrayClickAction { kNone, kMainWindow, kToggleQuickCard, kShowQuickCard };

inline TrayLeftClick ParseTrayLeftClick(std::string_view value) noexcept {
  return value == "quickCard" ? TrayLeftClick::kQuickCard
                             : TrayLeftClick::kMainWindow;
}

class TrayClickState {
 public:
  TrayClickAction Handle(TrayClickEvent event, TrayLeftClick target) noexcept {
    switch (event) {
      case TrayClickEvent::kLeftDown:
        skip_left_up_ = false;
        return TrayClickAction::kNone;
      case TrayClickEvent::kLeftDoubleClick:
        // The first release was already handled. The shell sends a double-click
        // message in place of the second press, then sends its release.
        skip_left_up_ = true;
        return TrayClickAction::kNone;
      case TrayClickEvent::kLeftUp:
        if (skip_left_up_) {
          skip_left_up_ = false;
          return TrayClickAction::kNone;
        }
        return target == TrayLeftClick::kQuickCard
                   ? TrayClickAction::kToggleQuickCard
                   : TrayClickAction::kMainWindow;
      case TrayClickEvent::kRightUp:
      case TrayClickEvent::kMenu:
        return TrayClickAction::kShowQuickCard;
    }
    return TrayClickAction::kNone;
  }

 private:
  bool skip_left_up_ = false;
};

class TrayDeferredFocusLoss {
 public:
  bool Begin(TrayLeftClick target, bool left_pressed,
             std::optional<bool> over_icon, std::uint64_t now,
             unsigned timeout) noexcept {
    // If the shell could not locate the icon, the release notification can
    // still identify the gesture. Bound that grace period in either case.
    if (target != TrayLeftClick::kQuickCard || !left_pressed ||
        !over_icon.value_or(true)) {
      return false;
    }
    if (!deadline_) deadline_ = now + timeout;
    return true;
  }

  bool Pending() const noexcept { return deadline_.has_value(); }
  void ConfirmDoubleClick() noexcept { double_click_ = Pending(); }
  bool Due(std::uint64_t now, bool left_pressed) const noexcept {
    return deadline_ && now >= *deadline_ && !(double_click_ && left_pressed);
  }
  bool Finish(bool active) noexcept {
    const bool dismiss = Pending() && !active;
    deadline_.reset();
    double_click_ = false;
    return dismiss;
  }

 private:
  std::optional<std::uint64_t> deadline_;
  bool double_click_ = false;
};

#endif  // RUNNER_TRAY_CLICK_STATE_H_
