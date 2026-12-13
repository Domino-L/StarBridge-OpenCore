#pragma once

#include "loading_window.h"
#include "native_holiday_calendar.h"
#include <cctype>
#include <string_view>

namespace native_holiday {
// Tiny top-level scanner: only `"holidayAppearance": false` turns the look
// off; anything missing, malformed or non-boolean keeps it on. No JSON
// runtime is loaded on the startup path.
inline bool ParseHolidayAppearance(std::string_view bytes) noexcept {
  constexpr std::string_view kKey = "holidayAppearance";
  int depth = 0;
  size_t i = 0;
  const auto skip_space = [&] {
    while (i < bytes.size() && std::isspace(static_cast<unsigned char>(bytes[i]))) ++i;
  };
  while (i < bytes.size()) {
    const char c = bytes[i];
    if (c == '{' || c == '[') { ++depth; ++i; continue; }
    if (c == '}' || c == ']') { --depth; ++i; continue; }
    if (c != '"') { ++i; continue; }
    const size_t start = ++i;
    while (i < bytes.size() && bytes[i] != '"') i += bytes[i] == '\\' ? 2 : 1;
    if (i >= bytes.size()) return true;
    const std::string_view text = bytes.substr(start, i - start);
    ++i;
    if (depth != 1 || text != kKey) continue;
    skip_space();
    if (i >= bytes.size() || bytes[i] != ':') continue;
    ++i;
    skip_space();
    return bytes.substr(i, 5) != "false";
  }
  return true;
}

inline bool ReadHolidayAppearance() noexcept {
  try {
    const auto root = loading_ui::DataDirectory();
    if (root.empty()) return true;
    const loading_record::PinnedFolder folder({root, root});
    if (!folder.Valid()) return true;
    // The existing bounded regular-file reader rejects links and oversize files.
    return ParseHolidayAppearance(loading_record::ReadRegularFile(
        folder.Child(L"application-preferences.v1.json")));
  } catch (...) { return true; }
}

inline const Holiday* StartupHoliday() noexcept {
  // Tests never inspect real user preferences or the process preview value.
#ifdef STARBRIDGE_NATIVE_HOLIDAY_TEST
  return nullptr;
#else
  static const Holiday* holiday = ResolveNativeHoliday(ReadHolidayAppearance());
  return holiday;
#endif
}
}  // namespace native_holiday
