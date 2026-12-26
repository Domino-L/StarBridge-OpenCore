#pragma once

#include "small_application_icon.h"
#include <algorithm>
#include <array>
#include <ctime>
#include <limits>
#include <string_view>

namespace native_holiday {
inline constexpr wchar_t kPreviewEnvironment[] = L"STARBRIDGE_HOLIDAY_PREVIEW";
// All looks follow the user's local calendar date (0.7.4.1), both endpoints included.
struct Holiday {
  const char* id;
  int start_month, start_day, end_month, end_day;
  SmallIconVariant icon;
  const wchar_t* mark_file;
  bool lunar = false;  // Dates come from kSpringStarts, one entry per year.
};
// Keep this table in parity with BuiltInHolidayCalendar (inclusive dates).
inline constexpr Holiday kHolidays[] = {
    {"xmas", 12, 11, 12, 31, SmallIconVariant::kXmas, L"xmas_mark_dark_surface.png"},
    {"newyear", 1, 1, 1, 3, SmallIconVariant::kNewYear, L"newyear_mark_dark_surface.png"},
    {"spring", 2, 5, 2, 12, SmallIconVariant::kSpring, L"spring_mark_dark_surface.png", true},
    {"halloween", 10, 24, 11, 1, SmallIconVariant::kHalloween, L"halloween_mark_dark_surface.png"},
};

// Lunar New Year's Eve as a Gregorian date; the season lasts 8 days. Keep in
// parity with springHolidayStarts. Years outside the table have no season:
// the table covers 2027-2036, so extend it (here and in Dart) before 2036 ends,
// or the spring look silently stops working from 2037.
struct SpringStart {
  int year, month, day;
};
inline constexpr SpringStart kSpringStarts[] = {
    {2027, 2, 5}, {2028, 1, 25}, {2029, 2, 12}, {2030, 2, 2}, {2031, 1, 22},
    {2032, 2, 10}, {2033, 1, 30}, {2034, 2, 18}, {2035, 2, 7}, {2036, 1, 27}};
inline constexpr int kSpringDays = 8;
inline const SpringStart* SpringStartIn(int year) noexcept {
  for (const auto& start : kSpringStarts)
    if (start.year == year) return &start;
  return nullptr;
}

struct Season {
  std::string_view id;
  int start_month, start_day, end_month, end_day;
  bool lunar;
};
constexpr Season MakeSeason(const Holiday& holiday) noexcept {
  return {holiday.id, holiday.start_month, holiday.start_day, holiday.end_month,
          holiday.end_day, holiday.lunar};
}
inline constexpr std::array<Season, 4> kSeasons{{
    MakeSeason(kHolidays[0]), MakeSeason(kHolidays[1]), MakeSeason(kHolidays[2]),
    MakeSeason(kHolidays[3])}};

inline bool Covers(const Holiday& holiday, int year, int month, int day) noexcept {
  if (holiday.lunar) {
    const auto* start = SpringStartIn(year);
    if (!start || month > 2) return false;
    // Day of year; exact for January and February.
    const int date = (month == 1 ? 0 : 31) + day;
    const int first = (start->month == 1 ? 0 : 31) + start->day;
    return date >= first && date < first + kSpringDays;
  }
  const int date = month * 100 + day;
  const int start = holiday.start_month * 100 + holiday.start_day;
  const int end = holiday.end_month * 100 + holiday.end_day;
  return start <= end ? date >= start && date <= end : date >= start || date <= end;
}

// Civil fields in the user's local zone; the UTC argument is kept only for the
// existing call shape and is not used.
inline const Holiday* ActiveNativeHoliday(const FILETIME&, const SYSTEMTIME& local) noexcept {
  for (const auto& holiday : kHolidays)
    if (Covers(holiday, local.wYear, local.wMonth, local.wDay)) return &holiday;
  return nullptr;
}
inline const Holiday* ActiveNativeHoliday(const SYSTEMTIME&, const SYSTEMTIME& local) noexcept {
  for (const auto& holiday : kHolidays)
    if (Covers(holiday, local.wYear, local.wMonth, local.wDay)) return &holiday;
  return nullptr;
}
inline std::string_view ActiveOn(int year, int month, int day) noexcept {
  for (const auto& holiday : kHolidays)
    if (Covers(holiday, year, month, day)) return holiday.id;
  return "default";
}
inline std::tm LocalTime(std::time_t instant) noexcept {
  std::tm local{};
#ifdef _WIN32
  // Refresh the CRT zone cache after Windows time-zone changes. This changes
  // no system settings and runs only when the calendar is evaluated.
  _tzset();
  localtime_s(&local, &instant);
#else
  localtime_r(&instant, &local);
#endif
  return local;
}
inline std::string_view ActiveNow(std::time_t now = std::time(nullptr)) noexcept {
  const auto local = LocalTime(now);
  return ActiveOn(local.tm_year + 1900, local.tm_mon + 1, local.tm_mday);
}
// mktime resolves each civil midnight separately, including DST at the end
// date. Adding a fixed 24 hours to an instant would be incorrect across DST.
inline std::time_t NextChangeAfter(std::time_t now) noexcept {
  const auto local = LocalTime(now);
  auto earliest = (std::numeric_limits<std::time_t>::max)();
  for (const auto& season : kSeasons) {
    for (int year = local.tm_year - 1; year <= local.tm_year + 1; ++year) {
      const auto* spring = season.lunar ? SpringStartIn(year + 1900) : nullptr;
      if (season.lunar && !spring) continue;
      for (bool end : {false, true}) {
        std::tm boundary{};
        boundary.tm_year = year;
        boundary.tm_mon = (spring ? spring->month
                           : end ? season.end_month
                                 : season.start_month) - 1;
        // mktime carries a day past the end of the month.
        boundary.tm_mday = spring ? spring->day + (end ? kSpringDays : 0)
                           : end  ? season.end_day + 1
                                  : season.start_day;
        boundary.tm_isdst = -1;
        const auto instant = std::mktime(&boundary);
        if (instant > now && instant < earliest) earliest = instant;
      }
    }
  }
  return earliest;
}

inline const Holiday* ResolveNativeHoliday(const FILETIME& utc,
    const SYSTEMTIME& local, std::wstring_view preview, bool enabled = true) noexcept {
  for (const auto& holiday : kHolidays) {
    const std::string_view id(holiday.id);
    if (preview.size() == id.size() &&
        std::equal(id.begin(), id.end(), preview.begin())) return &holiday;
  }
  return enabled ? ActiveNativeHoliday(utc, local) : nullptr;
}
inline const Holiday* ResolveNativeHoliday(bool enabled = true) noexcept {
  FILETIME utc{};
  SYSTEMTIME local{};
  GetSystemTimeAsFileTime(&utc);
  GetLocalTime(&local);
  wchar_t preview[64]{};
  const DWORD size = GetEnvironmentVariableW(kPreviewEnvironment, preview, 64);
  return ResolveNativeHoliday(utc, local,
      size && size < 64 ? std::wstring_view(preview, size) : std::wstring_view{}, enabled);
}
}  // namespace native_holiday
