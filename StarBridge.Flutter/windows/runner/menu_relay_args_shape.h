#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <variant>

// The caller validates action and opening before checking the remaining fields.
template <typename Map>
bool ValidMenuRelayArgs(const std::string& action, const Map& args) {
  constexpr std::size_t kBridgeRelayCancelBytes = 256;
  constexpr std::size_t kBridgeRelayRequestBytes = 2 * 1024 * 1024;
  using Key = typename Map::key_type;
  if (action == "hello") return args.size() == 2;
  if (action != "request" && action != "cancel" && action != "paused") return false;
  if (args.size() == 4) {
    const auto connection = args.find(Key("activityConnection"));
    if (connection == args.end()) return false;
    const auto* value = &connection->second;
    if (!std::get_if<std::monostate>(value) && !std::get_if<int32_t>(value) &&
        !std::get_if<int64_t>(value)) return false;
  } else if (args.size() != 3) {
    return false;
  }
  const auto item = args.find(Key("payload"));
  if (item == args.end()) return false;
  const auto* payload = std::get_if<std::string>(&item->second);
  return payload && payload->size() <=
      (action == "request" ? kBridgeRelayRequestBytes : kBridgeRelayCancelBytes);
}
