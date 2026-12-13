#ifndef RUNNER_MENU_RELAY_FORWARD_H_
#define RUNNER_MENU_RELAY_FORWARD_H_

#include <windows.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <variant>

#include "menu_relay_reply_guard.h"

// Both engines and the menu window timer use the same platform thread.
class MenuRelayForward {
 public:
  using Value = flutter::EncodableValue;
  using Result = flutter::MethodResult<Value>;
  static constexpr UINT_PTR kTimer = 0x5353;

  void Invoke(flutter::MethodChannel<Value>& primary, HWND window,
              const flutter::EncodableMap& args, bool hello,
              const bool& live_friends, std::shared_ptr<std::atomic_bool> life,
              std::unique_ptr<Result> result) {
    // The engine may retain its reply closure after timeout. Empty the shared
    // slot on completion so the original result is released immediately.
    auto pending = std::make_shared<std::unique_ptr<Result>>(std::move(result));
    auto take = [pending]() { return std::move(*pending); };
    auto guard = std::make_shared<Guard>(
        [take](const Value* value) {
          auto reply = take();
          if (value) reply->Success(*value);
          else reply->Success();
        },
        [take](const std::string& code, const std::string& message) {
          take()->Error(code, message);
        },
        [take]() { take()->Error("menu.closed", "Relay unavailable"); });

    const auto id = hello ? TrackHello(window, guard) : 0;
    if (hello && !id) {
      guard->Timeout();
      return;
    }
    auto can_reply = [this, life, guard, id]() {
      if (!*life || guard->done()) return false;
      // A primary reply may be dispatched before an overdue WM_TIMER.
      if (!id) return true;
      const auto deadline = RemoveHello(id);
      if (GetTickCount64() >= deadline) {
        guard->Timeout();
        return false;
      }
      return true;
    };
    primary.InvokeMethod("bridgeRelay", std::make_unique<Value>(args),
        std::make_unique<flutter::MethodResultFunctions<Value>>(
            [guard, can_reply, &live_friends](const Value* value) {
              if (!can_reply()) return;
              const auto* text = value ? std::get_if<std::string>(value) : nullptr;
              if (!live_friends) guard->Error("menu.closed", "Menu session changed");
              else if (text && text->size() > kReplyBytes)
                guard->Error("menu.relayTooLarge", "Reply too large");
              else guard->Success(value);
            },
            [guard, can_reply](const std::string& code, const std::string&, const Value*) {
              if (can_reply()) guard->Error(code, "Relay unavailable");
            },
            [guard, can_reply]() { if (can_reply()) guard->NotImplemented(); }));
  }

  void OnTimer() {
    while (!hellos_.empty()) {
      const auto& first = *hellos_.begin();
      const auto now = GetTickCount64();
      if (first.second.deadline > now) {
        const auto delay = static_cast<UINT>(first.second.deadline - now);
        if (!SetTimer(timer_window_, kTimer, delay, nullptr)) Drain();
        return;
      }
      ExpireFirst();
    }
  }

  void Drain() {
    while (!hellos_.empty()) ExpireFirst();
  }

 private:
  using Guard = MenuRelayReplyGuard<const Value*>;
  static constexpr UINT kHelloTimeoutMs = 10000;
  static constexpr std::size_t kReplyBytes = 10 * 1024 * 1024;
  struct PendingHello {
    ULONGLONG deadline;
    std::shared_ptr<Guard> guard;
  };

  uint64_t TrackHello(HWND window, const std::shared_ptr<Guard>& guard) {
    if (!window) return 0;
    const auto deadline = GetTickCount64() + kHelloTimeoutMs;
    if (hellos_.empty()) {
      if (!SetTimer(window, kTimer, kHelloTimeoutMs, nullptr)) return 0;
      timer_window_ = window;
    }
    const auto id = ++next_id_;
    hellos_.emplace(id, PendingHello{deadline, guard});
    return id;
  }

  ULONGLONG RemoveHello(uint64_t id) {
    auto entry = hellos_.extract(id);
    if (hellos_.empty()) {
      KillTimer(timer_window_, kTimer);
      timer_window_ = nullptr;
    }
    return entry.mapped().deadline;
  }

  void ExpireFirst() {
    const auto first = hellos_.begin();
    auto guard = first->second.guard;
    RemoveHello(first->first);
    guard->Timeout();
  }

  HWND timer_window_ = nullptr;
  uint64_t next_id_ = 0;
  std::map<uint64_t, PendingHello> hellos_;
};

#endif  // RUNNER_MENU_RELAY_FORWARD_H_
