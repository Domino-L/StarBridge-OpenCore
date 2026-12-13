#include "menu_relay_reply_guard.h"

#include <array>
#include <atomic>
#include <cstdio>
#include <string>
#include <thread>

namespace {

struct Reply {
  int successes = 0;
  int errors = 0;
  int unimplemented = 0;
  int value = 0;
  std::string code;
  std::string message;

  MenuRelayReplyGuard<int> MakeGuard() {
    return MenuRelayReplyGuard<int>(
        [this](int result) {
          ++successes;
          value = result;
        },
        [this](const std::string& error_code, const std::string& error_message) {
          ++errors;
          code = error_code;
          message = error_message;
        },
        [this] { ++unimplemented; });
  }
};

}  // namespace

int main() {
  int failed = 0;
  auto check = [&failed](bool condition, const char* name) {
    std::printf("%s|%s\n", condition ? "PASS" : "FAIL", name);
    if (!condition) ++failed;
  };

  Reply success;
  auto success_guard = success.MakeGuard();
  check(!success_guard.done(), "starts pending");
  check(success_guard.Success(42), "success claims completion");
  check(!success_guard.Timeout(), "timeout after success is ignored");
  check(success_guard.done() && success.successes == 1 && success.value == 42 &&
            success.errors == 0 && success.unimplemented == 0,
        "success delivers only its value");

  Reply timeout;
  auto timeout_guard = timeout.MakeGuard();
  check(timeout_guard.Timeout(), "timeout claims completion");
  check(!timeout_guard.Success(42), "success after timeout is ignored");
  check(timeout_guard.done() && timeout.errors == 1 &&
            timeout.code == "menu.closed" && timeout.message == "Relay timed out" &&
            timeout.successes == 0 && timeout.unimplemented == 0,
        "timeout delivers only the menu.closed error");

  std::atomic<int> callback_count{0};
  std::atomic<int> winner_count{0};
  std::atomic<int> ready_count{0};
  std::atomic<bool> start{false};
  MenuRelayReplyGuard<int> concurrent(
      [&](int) { ++callback_count; },
      [&](const std::string&, const std::string&) { ++callback_count; },
      [&] { ++callback_count; });
  constexpr int kWorkerCount = 8;
  std::array<std::thread, kWorkerCount> workers;
  for (int i = 0; i < kWorkerCount; ++i) {
    workers[i] = std::thread([&, i] {
      ++ready_count;
      while (!start.load()) std::this_thread::yield();

      bool won;
      switch (i % 4) {
        case 0:
          won = concurrent.Success(i);
          break;
        case 1:
          won = concurrent.Error("relay.error", "Relay failed");
          break;
        case 2:
          won = concurrent.NotImplemented();
          break;
        default:
          won = concurrent.Timeout();
          break;
      }
      if (won) ++winner_count;
    });
  }
  while (ready_count.load() != kWorkerCount) std::this_thread::yield();
  start.store(true);
  for (auto& worker : workers) worker.join();
  check(concurrent.done() && winner_count.load() == 1 && callback_count.load() == 1,
        "concurrent completions have one winner and run one callback");

  Reply error;
  auto error_guard = error.MakeGuard();
  check(error_guard.Error("relay.error", "Relay failed"), "error claims completion");
  check(!error_guard.Error("duplicate", "Duplicate error"), "duplicate error is ignored");
  check(!error_guard.NotImplemented(), "not implemented after error is ignored");
  check(error_guard.done() && error.errors == 1 && error.code == "relay.error" &&
            error.message == "Relay failed" && error.successes == 0 &&
            error.unimplemented == 0,
        "error delivers only its original code and message");

  Reply unimplemented;
  auto unimplemented_guard = unimplemented.MakeGuard();
  check(unimplemented_guard.NotImplemented(), "not implemented claims completion");
  check(!unimplemented_guard.NotImplemented(), "duplicate not implemented is ignored");
  check(!unimplemented_guard.Error("relay.error", "Relay failed"),
        "error after not implemented is ignored");
  check(unimplemented_guard.done() && unimplemented.unimplemented == 1 &&
            unimplemented.successes == 0 && unimplemented.errors == 0,
        "not implemented delivers only its callback");

  return failed == 0 ? 0 : 1;
}
