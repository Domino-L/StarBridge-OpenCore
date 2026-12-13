#include "draft_exit_confirmation.h"
#include <cstdlib>

void Check(bool value) { if (!value) std::abort(); }
int main() {
  DraftExitConfirmation gate;
  auto first = gate.Begin();
  Check(first != 0);
  Check(gate.Begin() == 0);
  Check(gate.Reply(first));  // saved: production confirms exit
  Check(!gate.Timeout());
  auto failed = gate.Begin();
  Check(gate.Fail(failed));
  Check(!gate.saved());
  auto retry = gate.Begin();
  Check(!gate.Force(failed));  // a new attempt revokes the old choice
  Check(!gate.Reply(failed));
  Check(gate.Reply(retry));  // second request can confirm exit
  const auto slow = gate.Begin();
  Check(slow != 0);
  Check(gate.Timeout());  // timeout shows a notice, but keeps the save pending
  Check(gate.Reply(slow));  // a slow successful save still completes this exit
  Check(!gate.Reply(retry));
  Check(!gate.Timeout());
  const auto hung = gate.Begin();
  Check(!gate.Force(hung));  // no implicit force before the notice
  Check(gate.Timeout());
  Check(!gate.saved());
  Check(gate.pending());  // never replying leaves the notice available
  Check(gate.Force(hung));
  Check(!gate.Reply(hung));
  const auto rejected = gate.Begin();
  Check(gate.Fail(rejected));
  Check(!gate.saved());
  Check(gate.Force(rejected));  // explicit choice on this failure only
  Check(!gate.Reply(rejected));
  const auto edited = gate.Begin();
  Check(gate.Fail(edited));
  gate.Cancel();  // any later user edit revokes that failure's choice
  Check(!gate.Force(edited));
  const auto reclaim = gate.Begin();
  Check(gate.Timeout());
  gate.Cancel();  // reclaim refuses on timeout, without a notice/override
  Check(!gate.Reply(reclaim));
  Check(!gate.saved());
  const auto cancelled = gate.Begin();
  Check(gate.Timeout());  // 3 s notice: user chooses Cancel exit.
  gate.Cancel();
  const auto new_close = gate.Begin();
  Check(new_close != cancelled);
  // Late success, failure, force and the old close-request acknowledgement
  // must leave the new timer and save round intact.
  Check(!gate.Reply(cancelled));
  Check(!gate.Fail(cancelled));
  Check(!gate.Force(cancelled));
  Check(gate.epoch() != cancelled);
  Check(gate.pending());
  Check(gate.Timeout());  // the new round can still show its notice
  Check(gate.Reply(new_close));
  return 0;
}
