#include "window_hidden_draft_rpc.h"
#include <cstdio>

// Exercise the exact production condition too, including null arguments and
// opening validation; only EncodableMap/Number are replaced by integer fixtures.
int Number(int opening, const char*) { return opening; }
bool Allowed(bool wanted_, const std::string& kind_, const std::string* op,
             bool current, bool has_map = true) {
  const int opening = current ? 1 : 0, snapshot_ = 1;
  const auto* map = has_map ? &opening : nullptr;
  bool refused = false;
#include "window_hidden_rpc_gate.inc"
  return !refused;
}

int main() {
  for (const std::string op : {"draftWrite", "draftClear", "draftFlush"}) {
    if (!HiddenDraftRpc("messages", &op)) return 1;
    if (!Allowed(false, "messages", &op, true) ||
        Allowed(false, "messages", &op, false) ||
        Allowed(false, "messages", &op, true, false)) return 5;
    for (const std::string kind : {"friends", "notifications", ""}) {
      if (HiddenDraftRpc(kind, &op)) return 2;
      if (Allowed(false, kind, &op, true)) return 6;
    }
  }
  for (const std::string op : {"draftRead", "send", "sendTrade", "sendReply",
      "markRead", "directory", "history", "trade", "navigate", "openOrder",
      "openInvite", "sendInvite", "profile", "", "draftFlushExtra"}) {
    if (HiddenDraftRpc("messages", &op)) {
      std::fprintf(stderr, "hidden RPC must refuse %s\n", op.c_str());
      return 3;
    }
    if (Allowed(false, "messages", &op, true) ||
        !Allowed(true, "messages", &op, true) ||
        Allowed(true, "messages", &op, false)) return 7;
  }
  return HiddenDraftRpc("messages", nullptr) ? 4 : 0;
}
