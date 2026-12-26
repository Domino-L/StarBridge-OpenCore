#ifndef STARBRIDGE_MANUAL_STATUS_COMMANDS_H_
#define STARBRIDGE_MANUAL_STATUS_COMMANDS_H_
#include <string_view>

// These gates only forward bounded UI intent to the primary owner. They never
// accept a remote presence value named offline or perform a mode transition.
inline bool IsMenuFriendAction(std::string_view action) {
  return action == "prepare" || action == "confirm" || action == "dismiss" ||
      action == "refresh" || action == "section" || action == "search" ||
      action == "presence" || action == "serviceUpdate" || action == "accountSafety";
}
inline bool IsTrayPrimaryAction(std::string_view action) {
  return action == "overlaySettings" || action == "toggleOverlay" ||
      action == "presence" ||
      // 0.7.4 TODO 24 (tray B): open the main window at the "now" item, and
      // apply a downloaded update through the update panel's own restart path.
      action == "openNow" || action == "restartUpdate";
}
#endif
