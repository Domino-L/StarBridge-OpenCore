#include "menu_relay_args_shape.h"

#include <cstdio>
#include <map>

using Value = std::variant<std::monostate, bool, int32_t, int64_t, double, std::string>;
using Map = std::map<std::string, Value>;

int main() {
  int failed = 0;
  auto check = [&failed](const Map& args, bool expected, const char* name) {
    const auto& action = std::get<std::string>(args.at("action"));
    const bool ok = ValidMenuRelayArgs(action, args) == expected;
    std::printf("%s|%s %s\n", ok ? "PASS" : "FAIL", action.c_str(), name);
    if (!ok) ++failed;
  };

  Map hello{{"opening", 1}, {"action", std::string("hello")}};
  check(hello, true, "accepts two keys");
  hello["activityConnection"] = std::monostate{};
  check(hello, false, "rejects three keys");
  check({{"opening", 1}, {"action", std::string("unknown")}, {"payload", std::string()}},
        false, "rejects unknown action");

  for (const std::string action : {"request", "cancel", "paused"}) {
    Map args{{"opening", 1}, {"action", action}, {"payload", std::string("{}")}};
    check(args, true, "accepts three keys");
    args["activityConnection"] = std::monostate{};
    check(args, true, "accepts null activityConnection");
    args["activityConnection"] = int32_t{7};
    check(args, true, "accepts int32 activityConnection");
    args["activityConnection"] = int64_t{1} << 33;
    check(args, true, "accepts int64 activityConnection");
    args["extra"] = 1;
    check(args, false, "rejects five keys");
    args.erase("activityConnection");
    check(args, false, "rejects extra as fourth key");
    args.erase("extra");
    args["activityConnection"] = true;
    check(args, false, "rejects boolean activityConnection");
    args["activityConnection"] = 1.0;
    check(args, false, "rejects double activityConnection");
    args["activityConnection"] = std::string("7");
    check(args, false, "rejects string activityConnection");
    args["activityConnection"] = 1;
    args.erase("payload");
    check(args, false, "rejects missing payload");
    args["payload"] = 1;
    check(args, false, "rejects non-string payload with four keys");
    const std::size_t limit = action == "request" ? 2097152 : 256;
    args["payload"] = std::string(limit + 1, 'x');
    check(args, false, "rejects oversized payload with four keys");
    args.erase("activityConnection");
    check(args, false, "rejects oversized payload with three keys");
    args["payload"] = std::string(limit, 'x');
    check(args, true, "accepts payload at byte limit");
    args["payload"] = 1;
    check(args, false, "rejects non-string payload with three keys");
  }
  return failed == 0 ? 0 : 1;
}
