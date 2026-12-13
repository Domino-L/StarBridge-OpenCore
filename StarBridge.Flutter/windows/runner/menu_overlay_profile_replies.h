#ifndef RUNNER_MENU_OVERLAY_PROFILE_REPLIES_H_
#define RUNNER_MENU_OVERLAY_PROFILE_REPLIES_H_

#include <windows.h>
#include <flutter/encodable_value.h>
#include <flutter/method_result.h>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <utility>

// Both engines and the window timer use the same platform thread.
class MenuOverlayProfileReplies {
 public:
  using Value = flutter::EncodableValue;
  using Result = flutter::MethodResult<Value>;
  static constexpr UINT_PTR kTimer = 0x5350;

  int64_t Track(HWND window, std::unique_ptr<Result> result) {
    const auto id = ++next_id_;
    const auto deadline = GetTickCount64() + kTimeoutMs;
    timer_window_ = window;
    pending_.emplace(id, Pending{deadline, std::move(result)});
    if (pending_.size() == 1 && !SetTimer(window, kTimer, kTimeoutMs, nullptr)) {
      Finish(id);
      return 0;
    }
    return id;
  }

  static void Reply(Result& result, int64_t opened_request = 0) {
    flutter::EncodableMap reply{{Value("opened"), Value(opened_request > 0)}};
    if (opened_request > 0) {
      reply.emplace(Value("profileChatRequest"), Value(opened_request));
    }
    result.Success(Value(std::move(reply)));
  }

  void Finish(int64_t id, bool opened = false) {
    const auto found = pending_.find(id);
    if (found == pending_.end()) return;
    const bool timely = GetTickCount64() < found->second.deadline;
    auto result = std::move(found->second.result);
    pending_.erase(found);
    if (pending_.empty()) {
      KillTimer(timer_window_, kTimer);
      timer_window_ = nullptr;
    }
    Reply(*result, opened && timely ? id : 0);
  }

  void OnTimer() {
    const auto now = GetTickCount64();
    while (!pending_.empty()) {
      const auto first = pending_.begin();
      if (first->second.deadline > now) {
        const auto delay = static_cast<UINT>(first->second.deadline - now);
        if (!SetTimer(timer_window_, kTimer, delay, nullptr)) Drain();
        return;
      }
      Finish(first->first);
    }
  }

  void Drain() {
    while (!pending_.empty()) Finish(pending_.begin()->first);
  }

 private:
  static constexpr UINT kTimeoutMs = 3000;
  struct Pending {
    ULONGLONG deadline;
    std::unique_ptr<Result> result;
  };
  HWND timer_window_ = nullptr;
  int64_t next_id_ = 0;
  std::map<int64_t, Pending> pending_;
};

// Windows' BinaryMessenger drops its reply closure synchronously when the
// send fails. MethodChannel owns this result through that closure.
class MenuOverlayProfileForwardReply : public MenuOverlayProfileReplies::Result {
 public:
  using Value = MenuOverlayProfileReplies::Value;

  explicit MenuOverlayProfileForwardReply(std::function<void(const Value*)> finish)
      : finish_(std::move(finish)) {}
  ~MenuOverlayProfileForwardReply() override { Complete(nullptr); }

 protected:
  void SuccessInternal(const Value* value) override { Complete(value); }
  void ErrorInternal(const std::string&, const std::string&, const Value*) override {
    Complete(nullptr);
  }
  void NotImplementedInternal() override { Complete(nullptr); }

 private:
  void Complete(const Value* value) {
    if (auto finish = std::exchange(finish_, nullptr)) finish(value);
  }
  std::function<void(const Value*)> finish_;
};

#endif
