#ifndef STARBRIDGE_DRAFT_EXIT_CONFIRMATION_H_
#define STARBRIDGE_DRAFT_EXIT_CONFIRMATION_H_
#include <cstdint>

// A timeout only exposes a choice. It never grants permission to destroy an
// engine. Replies and explicit choices belong to exactly one save attempt.
class DraftExitConfirmation {
 public:
  uint64_t Begin() {
    if (pending_) return 0;
    pending_ = true; waiting_ = failed_ = saved_ = false;
    return ++epoch_;
  }
  bool Reply(uint64_t epoch) {
    if (epoch != epoch_) return false;
    if (saved_) return true;
    if (!pending_) return false;
    pending_ = false;
    saved_ = true; waiting_ = false;
    return true;
  }
  bool Fail(uint64_t epoch) {
    if (epoch != epoch_ || !pending_) return false;
    pending_ = waiting_ = false; failed_ = true;
    return true;
  }
  bool Timeout() {
    if (!pending_ || waiting_) return false;
    waiting_ = true;
    return true;
  }
  bool Force(uint64_t epoch) {
    if (epoch != epoch_ || (!waiting_ && !failed_)) return false;
    Cancel();
    return true;
  }
  void Cancel() {
    pending_ = waiting_ = failed_ = saved_ = false;
    ++epoch_;
  }
  uint64_t epoch() const { return epoch_; }
  bool pending() const { return pending_; }
  bool saved() const { return saved_; }
 private:
  bool pending_ = false, waiting_ = false, failed_ = false, saved_ = false;
  uint64_t epoch_ = 0;
};
#endif
