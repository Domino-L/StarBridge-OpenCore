#pragma once
#include <windows.h>
#include <string>

namespace silent_update_exit {
// Retained by the helper before its receipt, so revocation survives client exit.
inline HANDLE& Event() { static HANDLE event = nullptr; return event; }
inline bool Begin() {
  FILETIME creation{}, exit{}, kernel{}, user{};
  if (!GetProcessTimes(GetCurrentProcess(), &creation, &exit, &kernel, &user)) return false;
  ULARGE_INTEGER time{};
  time.LowPart = creation.dwLowDateTime; time.HighPart = creation.dwHighDateTime;
  const auto ticks = time.QuadPart + 504911232000000000ULL;
  const auto name = L"Local\\StarBridge.SilentExit." + std::to_wstring(GetCurrentProcessId()) + L"." + std::to_wstring(ticks);
  // Revocation is monotonic for this client lifetime. A later close attempt
  // must never reset a signal an already prepared helper still observes.
  if (!Event()) Event() = CreateEventW(nullptr, TRUE, FALSE, name.c_str());
  return Event() && WaitForSingleObject(Event(), 0) == WAIT_TIMEOUT;
}
inline void Revoke() { if (Event()) SetEvent(Event()); }
}
