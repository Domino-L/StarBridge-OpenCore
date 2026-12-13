#pragma once

// D344: clear the in-game browser's own WebView2 data folder. 调度 rules:
// only that folder, only after the browser has closed, and report failure.
#include <windows.h>

#include <functional>
#include <map>
#include <string>

namespace menu_browser_data {

// The folder must be the menu browser's own: the product profile
// (...\StarBridge\MenuBrowser) or the hidden test fixture's profile.
inline bool IsOwnProfile(const std::wstring& path) {
  const auto ends_with = [&path](const wchar_t* tail) {
    const std::wstring suffix(tail);
    if (path.size() <= suffix.size()) return false;
    return _wcsicmp(path.c_str() + path.size() - suffix.size(), suffix.c_str()) == 0;
  };
  return ends_with(L"\\StarBridge\\MenuBrowser") || ends_with(L"\\menu-browser-native-profile");
}

// Deletes a folder tree without ever following a link: a symbolic link or
// junction inside is removed as the link itself, never its target (调度).
inline bool RemoveTree(const std::wstring& folder, std::wstring& failed) {
  WIN32_FIND_DATAW entry{};
  const HANDLE find = FindFirstFileExW((folder + L"\\*").c_str(), FindExInfoBasic, &entry,
      FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
  bool ok = true;
  if (find != INVALID_HANDLE_VALUE) {
    do {
      const std::wstring name = entry.cFileName;
      if (name == L"." || name == L"..") continue;
      const std::wstring path = folder + L"\\" + name;
      const DWORD attributes = entry.dwFileAttributes;
      if (attributes & FILE_ATTRIBUTE_READONLY) SetFileAttributesW(path.c_str(), attributes & ~FILE_ATTRIBUTE_READONLY);
      bool removed;
      if (attributes & FILE_ATTRIBUTE_REPARSE_POINT) {
        // the link only: a directory link is removed with RemoveDirectory,
        // which never touches what it points to
        removed = (attributes & FILE_ATTRIBUTE_DIRECTORY) ? RemoveDirectoryW(path.c_str()) != FALSE
                                                          : DeleteFileW(path.c_str()) != FALSE;
      } else if (attributes & FILE_ATTRIBUTE_DIRECTORY) {
        removed = RemoveTree(path, failed);
      } else {
        removed = DeleteFileW(path.c_str()) != FALSE;
      }
      if (!removed) { ok = false; if (failed.empty()) failed = path; }
    } while (FindNextFileW(find, &entry));
    FindClose(find);
  }
  if (!ok) return false;
  if (!RemoveDirectoryW(folder.c_str())) { failed = folder; return false; }
  return true;
}

// A one-shot timer on the calling (UI) thread: [run] is called from its
// message loop after [ms], unless Cancel came first. Returns 0 on failure.
inline std::map<UINT_PTR, std::function<void()>>& PendingTimers() {
  static std::map<UINT_PTR, std::function<void()>> timers;
  return timers;
}
inline void CALLBACK OnTimer(HWND, UINT, UINT_PTR id, DWORD) {
  KillTimer(nullptr, id);
  auto& timers = PendingTimers();
  const auto found = timers.find(id);
  if (found == timers.end()) return;
  const auto run = std::move(found->second);
  timers.erase(found);
  run();
}
inline UINT_PTR After(UINT ms, std::function<void()> run) {
  const UINT_PTR id = SetTimer(nullptr, 0, ms, OnTimer);
  if (id) PendingTimers()[id] = std::move(run);
  return id;
}
inline void Cancel(UINT_PTR id) {
  if (!id) return;
  KillTimer(nullptr, id);
  PendingTimers().erase(id);
}

// Deletes the folder. True when it is gone afterwards (or never existed).
inline bool Clear(const std::wstring& profile, std::wstring& failure) {
  if (profile.empty() || !IsOwnProfile(profile)) { failure = L"not the menu browser folder"; return false; }
  const DWORD attributes = GetFileAttributesW(profile.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES) {
    const DWORD error = GetLastError();
    if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND) return true;
    failure = L"cannot read the folder"; return false;
  }
  // A link or mount point could lead outside the folder: never follow one.
  if ((attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0 || (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    failure = L"not a plain folder"; return false;
  }
  std::wstring failed_path;
  if (!RemoveTree(profile, failed_path)) { failure = L"files are still in use"; return false; }
  return true;
}

}  // namespace menu_browser_data
