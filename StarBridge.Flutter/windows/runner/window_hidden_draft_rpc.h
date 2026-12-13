#ifndef RUNNER_WINDOW_HIDDEN_DRAFT_RPC_H_
#define RUNNER_WINDOW_HIDDEN_DRAFT_RPC_H_
#include <string>

// Hidden engines can finish local persistence, never read or invoke business
// operations. Opening validation and the primary's account/scope gate still run.
inline bool HiddenDraftRpc(const std::string& kind, const std::string* op) {
  return kind == "messages" && op &&
      (*op == "draftWrite" || *op == "draftClear" || *op == "draftFlush");
}
#endif
