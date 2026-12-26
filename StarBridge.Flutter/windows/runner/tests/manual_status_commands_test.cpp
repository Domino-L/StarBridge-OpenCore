#include "manual_status_commands.h"
#include <cstdio>
#include <initializer_list>
int main() {
  int failed = 0;
  auto check = [&failed](bool good, const char* name) {
    std::printf("%s|%s\n", good ? "PASS" : "FAIL", name);
    if (!good) ++failed;
  };
  check(!IsMenuFriendAction("offlineMode"), "manual connection action is rejected");
  check(!IsTrayPrimaryAction("offlineMode"), "manual connection action is rejected");
  check(!IsMenuFriendAction("resumeOnline"), "manual connection action is rejected");
  check(!IsTrayPrimaryAction("resumeOnline"), "manual connection action is rejected");
  check(IsMenuFriendAction("presence") && IsTrayPrimaryAction("presence"), "original presence route retained");
  check(IsMenuFriendAction("accountSafety") && !IsTrayPrimaryAction("accountSafety") &&
        !IsMenuFriendAction("accountSafety.extra"), "only the exact friend appeal intent is forwarded");
  // 0.7.4 TODO 24: the tray B quick card adds exactly two primary actions.
  check(IsTrayPrimaryAction("openNow"), "tray forwards open-now intent");
  check(IsTrayPrimaryAction("restartUpdate"), "tray forwards restart-update intent");
  check(!IsMenuFriendAction("openNow") && !IsMenuFriendAction("restartUpdate"), "friend menu does not gain tray actions");
  for (const char* bad : {"offline", "logout", "offlineMode.extra", "resumeOnline.extra", "onboarding.mode.offline", "presence.offline", "",
                          "openNow.extra", "restartUpdate.extra", "restart", "update", "install", "openNowX", "OpenNow"}) {
    check(!IsMenuFriendAction(bad) && !IsTrayPrimaryAction(bad), "unknown transport action rejected");
  }
  return failed ? 1 : 0;
}
