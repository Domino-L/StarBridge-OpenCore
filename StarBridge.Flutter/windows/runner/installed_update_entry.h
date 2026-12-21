#pragma once
#include <windows.h>
#include <string>

namespace installed_update_entry {
// The helper opens this exact sibling with FileShare.None. The file can remain
// after a crash; only a live sharing lock defers startup.
inline bool AllowsStart(const std::wstring& installation, bool probe) {
  const auto path = installation + L".starbridge-update.lock";
  const auto handle = CreateFileW(path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    const auto error = GetLastError();
    return probe || error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND;
  }
  CloseHandle(handle);
  return true;
}
}
