#include "friends_window_bridge.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <cstdio>
#include <map>

using V = flutter::EncodableValue;
using M = flutter::EncodableMap;

class DiagnoseMessenger : public flutter::BinaryMessenger {
 public:
  std::map<std::string, flutter::BinaryMessageHandler> handlers;
  V reply;
  bool answered = false;
  void Send(const std::string&, const uint8_t*, size_t,
            flutter::BinaryReply callback) const override {
    if (callback) callback(nullptr, 0);
  }
  void SetMessageHandler(const std::string& channel,
                        flutter::BinaryMessageHandler handler) override {
    handlers[channel] = std::move(handler);
  }
  void Diagnose(const std::string& kind) {
    answered = false;
    const auto& codec = flutter::StandardMethodCodec::GetInstance();
    const auto bytes = codec.EncodeMethodCall(flutter::MethodCall<V>("diagnose", nullptr));
    handlers.at("starbridge/" + kind + "-primary")(
        bytes->data(), bytes->size(), [this](const uint8_t* data, size_t size) {
          class Reply : public flutter::MethodResult<V> {
           public:
            explicit Reply(DiagnoseMessenger& owner) : owner_(owner) {}
           protected:
            void SuccessInternal(const V* value) override {
              owner_.answered = true;
              owner_.reply = value ? *value : V();
            }
            void ErrorInternal(const std::string&, const std::string&, const V*) override {}
            void NotImplementedInternal() override {}
           private:
            DiagnoseMessenger& owner_;
          } reply(*this);
          flutter::StandardMethodCodec::GetInstance().DecodeAndProcessResponseEnvelope(
              data, size, &reply);
        });
  }
};

int main() {
  int failures = 0;
  const auto check = [&](bool ok, const char* label) {
    std::printf("%s|%s\n", ok ? "PASS" : "FAIL", label);
    if (!ok) ++failures;
  };
  const HWND foreground = GetForegroundWindow();
  for (const std::string kind : {"friends", "messages", "notifications"}) {
    DiagnoseMessenger messenger;
    // No prepare/show: diagnose must not construct an HWND or Flutter engine.
    FriendsWindowBridge bridge(nullptr, &messenger, L"unused", kind);
    messenger.Diagnose(kind);
    const auto* state = std::get_if<M>(&messenger.reply);
    check(messenger.answered && state && state->size() == 9,
          "diagnose returns a bounded map through the real method channel");
    if (!state) continue;
    for (const auto* field : {"visible", "iconic", "foreground", "rectIntersectsMonitor",
                             "ownerVisible", "ownerForeground", "mainActive", "nativeShown"}) {
      const auto entry = state->find(V(field));
      check(entry != state->end() && std::get_if<bool>(&entry->second) &&
            entry->second == V(false), field);
    }
    const auto since = state->find(V("sinceStartMs"));
    check(since != state->end() && std::get_if<int64_t>(&since->second),
          "process elapsed time is numeric");
    check(GetForegroundWindow() == foreground, "diagnose never changes foreground");
  }
  std::printf("SUMMARY|%d failures\n", failures);
  return failures ? 1 : 0;
}
