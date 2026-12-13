#ifndef RUNNER_SOCIAL_READ_ADMISSION_H_
#define RUNNER_SOCIAL_READ_ADMISSION_H_

#include <windows.h>
#include <flutter/encodable_value.h>
#include <string>

// Shared with the native fixture so the real RPC field shape and HWND gate
// stay covered without bootstrapping account/Host transport.
inline const char* SocialReadRefusal(HWND window,
                                     const flutter::EncodableMap& request) {
  const auto text = [&request](const char* key) -> const std::string* {
    const auto it = request.find(flutter::EncodableValue(key));
    return it == request.end() ? nullptr : std::get_if<std::string>(&it->second);
  };
  const auto* op = text("op");
  const auto* operation = text("operation");
  const bool read = op && (*op == "markRead" ||
      (*op == "trade" && operation && *operation == "read"));
  return read && (IsIconic(window) || !IsWindowVisible(window) ||
                 GetForegroundWindow() != window)
      ? "window.inactive" : nullptr;
}

#endif  // RUNNER_SOCIAL_READ_ADMISSION_H_
