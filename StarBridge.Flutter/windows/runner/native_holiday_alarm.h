#ifndef RUNNER_NATIVE_HOLIDAY_ALARM_H_
#define RUNNER_NATIVE_HOLIDAY_ALARM_H_

#include <windows.h>
#include "native_holiday_calendar.h"

// A single absolute threadpool alarm, with no periodic interval or Win32
// SetTimer delay cap. Only the window thread reads the calendar and rearms it.
class NativeHolidayAlarm {
 public:
  NativeHolidayAlarm(HWND window, UINT message) : window_(window), message_(message) {
    timer_ = CreateThreadpoolTimer([](PTP_CALLBACK_INSTANCE, void* context,
                                      PTP_TIMER) {
      const auto* self = static_cast<NativeHolidayAlarm*>(context);
      PostMessageW(self->window_, self->message_, 0, 0);
    }, this, nullptr);
    Rearm();
  }
  ~NativeHolidayAlarm() {
    if (!timer_) return;
    SetThreadpoolTimer(timer_, nullptr, 0, 0);
    WaitForThreadpoolTimerCallbacks(timer_, TRUE);
    CloseThreadpoolTimer(timer_);
  }
  NativeHolidayAlarm(const NativeHolidayAlarm&) = delete;
  NativeHolidayAlarm& operator=(const NativeHolidayAlarm&) = delete;

  void Rearm() noexcept {
    if (!timer_) return;
    const auto boundary = native_holiday::NextChangeAfter(std::time(nullptr));
    ULARGE_INTEGER ticks{};
    ticks.QuadPart = (static_cast<ULONGLONG>(boundary) + 11644473600ULL) * 10000000ULL;
    FILETIME due{ticks.LowPart, ticks.HighPart};
    SetThreadpoolTimer(timer_, &due, 0, 0);
  }

 private:
  const HWND window_;
  const UINT message_;
  PTP_TIMER timer_ = nullptr;
};
#endif
