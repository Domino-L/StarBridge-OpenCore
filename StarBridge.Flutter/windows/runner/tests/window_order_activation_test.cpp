#include <cstdio>
#include <string>

// Execute the activation block extracted verbatim from the production RPC
// handler, substituting only desktop APIs. No real window or focus changes.
constexpr int SW_RESTORE = 9, SW_SHOW = 5;
int owner_ = 1, shows = 0, activations = 0, last_show = 0;
bool iconic = false;
bool IsIconic(int) { return iconic; }
void ShowWindow(int window, int command) {
  if (window == owner_) ++shows;
  last_show = command;
}
void SetForegroundWindow(int window) { if (window == owner_) ++activations; }
void Forward(const std::string* op) {
#include "window_activation_block.inc"
}
int main() {
  for (const bool minimized : {false, true}) {
    iconic = minimized;
    for (const std::string op : {"profile", "openInvite", "sendInvite", "navigate", "openOrder"}) {
      shows = activations = 0;
      Forward(&op);
      if (shows != 1 || activations != 1 || last_show != (iconic ? SW_RESTORE : SW_SHOW)) {
        std::fprintf(stderr, "FAIL: %s must restore/show and activate primary\n", op.c_str());
        return 1;
      }
    }
  }
  shows = activations = 0;
  const std::string background = "directory";
  Forward(&background);
  Forward(nullptr);
  return shows == 0 && activations == 0 ? 0 : 1;
}
