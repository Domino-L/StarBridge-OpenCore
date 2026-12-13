#ifndef RUNNER_MENU_RELAY_REPLY_GUARD_H_
#define RUNNER_MENU_RELAY_REPLY_GUARD_H_

#include <atomic>
#include <functional>
#include <string>
#include <utility>

template <typename Value>
class MenuRelayReplyGuard {
 public:
  using SuccessCallback = std::function<void(Value)>;
  using ErrorCallback =
      std::function<void(const std::string&, const std::string&)>;
  using NotImplementedCallback = std::function<void()>;

  MenuRelayReplyGuard(SuccessCallback on_success, ErrorCallback on_error,
                      NotImplementedCallback on_not_implemented)
      : on_success_(std::move(on_success)),
        on_error_(std::move(on_error)),
        on_not_implemented_(std::move(on_not_implemented)) {}

  bool Success(Value value) {
    if (done_.exchange(true)) return false;
    on_success_(std::move(value));
    return true;
  }

  bool Error(const std::string& code, const std::string& message) {
    if (done_.exchange(true)) return false;
    on_error_(code, message);
    return true;
  }

  bool NotImplemented() {
    if (done_.exchange(true)) return false;
    on_not_implemented_();
    return true;
  }

  bool Timeout() { return Error("menu.closed", "Relay timed out"); }

  // A caller has claimed completion before invoking its callback.
  bool done() const { return done_.load(); }

 private:
  const SuccessCallback on_success_;
  const ErrorCallback on_error_;
  const NotImplementedCallback on_not_implemented_;
  std::atomic<bool> done_{false};
};

#endif  // RUNNER_MENU_RELAY_REPLY_GUARD_H_
