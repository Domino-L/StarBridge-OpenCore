#include "native_holiday_preferences.h"
#include <cstdlib>
#include <iostream>
#include <string>
#include "native_window_icon_mirror.h"
#include <cstdio>

// No real user data is accessed by this executable.
namespace loading_ui { std::wstring DataDirectory() { return {}; } }
namespace {
int failures = 0, checks = 0;
void Check(bool ok, const char* label) {
  ++checks;
  if (!ok) ++failures;
  std::printf("%s|%s\n", ok ? "PASS" : "FAIL", label);
}
SYSTEMTIME Time(WORD month, WORD day, WORD hour = 0, WORD minute = 0) {
  SYSTEMTIME time{};
  time.wYear = 2026; time.wMonth = month; time.wDay = day;
  time.wHour = hour; time.wMinute = minute;
  return time;
}
bool Xmas(SYSTEMTIME utc) {
  const auto* holiday = native_holiday::ActiveNativeHoliday(utc, Time(6, 1));
  return holiday && std::string_view(holiday->id) == "xmas";
}
LRESULT CALLBACK Popup(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == SmallIconVariantChangedMessage()) {
    auto* mirror = reinterpret_cast<NativeWindowIconMirror*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (mirror) mirror->Refresh();
  }
  return DefWindowProcW(window, message, wparam, lparam);
}
void CheckExit(bool passed, const std::string& message) {
  if (!passed) {
    std::cerr << "FAIL: " << message << "\n";
    std::exit(1);
  }
}
std::time_t Utc(int year, int month, int day) {
  std::tm date{};
  date.tm_year = year - 1900;
  date.tm_mon = month - 1;
  date.tm_mday = day;
#ifdef _WIN32
  return _mkgmtime(&date);
#else
  return timegm(&date);
#endif
}
std::string_view AtOffset(std::time_t instant, int offset_hours) {
  const auto civil = instant + offset_hours * 3600;
  std::tm wall{};
#ifdef _WIN32
  gmtime_s(&wall, &civil);
#else
  gmtime_r(&civil, &wall);
#endif
  return native_holiday::ActiveOn(wall.tm_year + 1900, wall.tm_mon + 1, wall.tm_mday);
}
}
void RunLocalDateChecks() {
  int local_checks = 0;
  for (const int offset : {8, -6, -10, 14}) {
    for (const auto& season : native_holiday::kSeasons) {
      const auto start = Utc(2027, season.start_month, season.start_day) - offset * 3600;
      const auto end = Utc(2027, season.end_month, season.end_day + 1) - offset * 3600;
      const std::string label = std::string(season.id) + " UTC" + std::to_string(offset);
      CheckExit(AtOffset(start - 1, offset) != season.id, label + " before start");
      CheckExit(AtOffset(start, offset) == season.id, label + " at start");
      CheckExit(AtOffset(end - 1, offset) == season.id, label + " last second");
      CheckExit(AtOffset(end, offset) != season.id, label + " after end");
      local_checks += 4;
    }
    const auto newyear = Utc(2027, 1, 1) - offset * 3600;
    CheckExit(AtOffset(newyear - 1, offset) == "xmas", "Christmas handover");
    CheckExit(AtOffset(newyear, offset) == "newyear", "New Year handover");
    CheckExit(AtOffset(Utc(2027, 1, 4) - offset * 3600, offset) == "default", "restore");
    local_checks += 3;
    // Spring Festival moves with the lunar calendar.
    const auto early = Utc(2028, 1, 25) - offset * 3600;
    CheckExit(AtOffset(early - 1, offset) == "default", "spring 2028 before start");
    CheckExit(AtOffset(early, offset) == "spring", "spring 2028 start");
    CheckExit(AtOffset(Utc(2028, 2, 2) - offset * 3600 - 1, offset) == "spring", "spring 2028 last second");
    CheckExit(AtOffset(Utc(2028, 2, 2) - offset * 3600, offset) == "default", "spring 2028 end");
    CheckExit(AtOffset(Utc(2028, 2, 8) - offset * 3600, offset) == "default", "2027 dates unused in 2028");
    CheckExit(AtOffset(Utc(2037, 2, 14) - offset * 3600, offset) == "default", "no spring past the table");
    local_checks += 6;
  }
  // Exercise the production localtime/mktime scheduler, without changing TZ.
  for (const auto& season : native_holiday::kSeasons) {
    std::tm start{};
    start.tm_year = 2027 - 1900;
    start.tm_mon = season.start_month - 1;
    start.tm_mday = season.start_day;
    start.tm_isdst = -1;
    const auto boundary = std::mktime(&start);
    CheckExit(native_holiday::NextChangeAfter(boundary - 1) == boundary, "nearest start");
    CheckExit(native_holiday::ActiveNow(boundary - 1) != season.id, "local production before start");
    CheckExit(native_holiday::ActiveNow(boundary) == season.id, "local production start");
    std::tm end{};
    end.tm_year = 2027 - 1900;
    end.tm_mon = season.end_month - 1;
    end.tm_mday = season.end_day + 1;
    end.tm_isdst = -1;
    const auto finish = std::mktime(&end);
    CheckExit(native_holiday::NextChangeAfter(boundary) == finish, "nearest end");
    CheckExit(native_holiday::ActiveNow(finish - 1) == season.id, "local production last second");
    CheckExit(native_holiday::ActiveNow(finish) != season.id, "local production end");
    local_checks += 6;
  }
  std::cout << local_checks << " local_checks passed; 0 failed\n";
}

int main() {
  RunLocalDateChecks();
  // Local civil date only: the UTC argument must never move a boundary.
  for (const auto utc_probe : {Time(6, 1), Time(12, 10, 16), Time(12, 11, 15)}) {
    const auto* before = native_holiday::ActiveNativeHoliday(utc_probe, Time(12, 10, 23, 59));
    const auto* start = native_holiday::ActiveNativeHoliday(utc_probe, Time(12, 11));
    const auto* last = native_holiday::ActiveNativeHoliday(utc_probe, Time(12, 31, 23, 59));
    const auto* newyear = native_holiday::ActiveNativeHoliday(utc_probe, Time(1, 1));
    const auto* gap = native_holiday::ActiveNativeHoliday(utc_probe, Time(1, 4));
    Check(!before, "local Dec 10 23:59 off");
    Check(start && std::string_view(start->id) == "xmas", "local Dec 11 00:00 on");
    Check(last && std::string_view(last->id) == "xmas", "local Dec 31 23:59 on");
    Check(newyear && std::string_view(newyear->id) == "newyear", "local Jan 1 New Year");
    Check(!gap, "local Jan 4 off");
  }
  for (const auto day : {Time(10, 23), Time(10, 24), Time(11, 1), Time(11, 2)}) {
    const auto* holiday = native_holiday::ActiveNativeHoliday(Time(6, 1), day);
    const bool expected = day.wDay == 24 || day.wDay == 1;
    Check((holiday && std::string_view(holiday->id) == "halloween") == expected,
          "Halloween local inclusive boundary independent of UTC");
  }
  FILETIME utc{};
  auto time = Time(6, 1);
  SystemTimeToFileTime(&time, &utc);
  for (const auto& holiday : native_holiday::kHolidays) {
    const std::wstring preview(holiday.id, holiday.id + std::char_traits<char>::length(holiday.id));
    Check(native_holiday::ResolveNativeHoliday(utc, time, preview) == &holiday, "preview overrides date");
    Check(native_holiday::ResolveNativeHoliday(utc, time, preview, false) == &holiday, "preview ignores switch");
  }
  Check(!native_holiday::ResolveNativeHoliday(utc, time, L"unknown"), "unknown preview no active date");
  time = Time(12, 11);
  SystemTimeToFileTime(&time, &utc);
  Check(native_holiday::ResolveNativeHoliday(utc, time, L"unknown") == &native_holiday::kHolidays[0],
        "unknown preview falls back to date");
  Check(!native_holiday::ResolveNativeHoliday(utc, time, L"", false), "disabled beats calendar");
  Check(!native_holiday::ParseHolidayAppearance(R"({"holidayAppearance":false})"), "stored preference off");
  for (auto bytes : {"", "{}", "{broken",
       "{\"holidayAppearance\":\"false\"}", "{\"holidayAppearance\":null}",
       "{\"holidayAppearance\":true}", "{\"nested\":{\"holidayAppearance\":false}}"})
    Check(native_holiday::ParseHolidayAppearance(bytes), "missing malformed non-boolean defaults on");

  WNDCLASSW cls{};
  cls.lpfnWndProc = Popup; cls.lpszClassName = L"StarBridge.Holiday.HiddenTest";
  RegisterClassW(&cls);
  const auto owner = CreateWindowW(cls.lpszClassName, L"", 0, 0, 0, 10, 10, nullptr, nullptr, nullptr, nullptr);
  const auto popup = CreateWindowW(cls.lpszClassName, L"", 0, 0, 0, 10, 10, nullptr, nullptr, nullptr, nullptr);
  Check(owner && popup && !IsWindowVisible(owner) && !IsWindowVisible(popup), "hidden mirror fixture");
  NativeWindowIconMirror mirror;
  SetWindowLongPtrW(popup, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&mirror));
  const auto first = CopyIcon(LoadIconW(nullptr, IDI_APPLICATION));
  const auto second = CopyIcon(LoadIconW(nullptr, IDI_WARNING));
  SendMessageW(owner, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(first));
  mirror.Attach(owner, popup);
  const auto before = SendMessageW(popup, WM_GETICON, ICON_SMALL, 0);
  Check(before && before != reinterpret_cast<LRESULT>(first), "mirror owns icon copy");
  SendMessageW(owner, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(second));
  SendMessageW(owner, SmallIconVariantChangedMessage(), 0, 0);
  const auto after = SendMessageW(popup, WM_GETICON, ICON_SMALL, 0);
  Check(after != before, "owner forwards variant to existing popup");
  mirror.Reset();
  const auto cleared = SendMessageW(popup, WM_GETICON, ICON_SMALL, 0);
  Check(!cleared, "reset clears borrowed window slot");
  DestroyWindow(popup); DestroyWindow(owner);
  DestroyIcon(first); DestroyIcon(second);
  std::printf("checks=%d failures=%d\n", checks, failures);
  return failures ? 1 : 0;
}
