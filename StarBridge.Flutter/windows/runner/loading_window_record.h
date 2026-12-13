#pragma once

#include "rsi_tool_notice_store.h"

#include <atomic>
#include <optional>
#include <string_view>

namespace loading_record {
using Path = std::filesystem::path;
using Folder = rsi_tool_notice::NoticeFolder;
using PinnedFolder = rsi_tool_notice::PinnedFolder;

inline Folder StartupFolder() {
  auto folder = rsi_tool_notice::NoticesFolder();
  if (!folder.spelled.empty()) {
    folder.spelled.replace_filename(L"Startup");
    folder.expected.replace_filename(L"Startup");
  }
  return folder;
}

inline bool MakeDirectory(const Path& path) {
  if (CreateDirectoryW(path.c_str(), nullptr) == FALSE &&
      GetLastError() != ERROR_ALREADY_EXISTS) return false;
  const auto flags = GetFileAttributesW(path.c_str());
  return flags != INVALID_FILE_ATTRIBUTES &&
         (flags & FILE_ATTRIBUTE_DIRECTORY) &&
         !(flags & FILE_ATTRIBUTE_REPARSE_POINT);
}

// Pin both components. LocalAppData itself may be redirected.
class StartupFolderAccess {
 public:
  StartupFolderAccess(Folder folder, bool create)
      : folder_(std::move(folder)), parent_(PinParent(create)),
        startup_(PinStartup(create)) {}
  bool Valid() const { return startup_.Valid(); }
  Path Child(const wchar_t* name) const { return startup_.Child(name); }

 private:
  Folder PinParent(bool create) const {
    if (folder_.spelled.empty()) return {};
    Folder parent{folder_.spelled.parent_path(), folder_.expected.parent_path()};
    if (create && !MakeDirectory(parent.spelled)) return {};
    return parent;
  }
  Folder PinStartup(bool create) const {
    if (!parent_.Valid()) return {};
    Folder target{parent_.Child(L"Startup"), folder_.expected};
    if (create && !MakeDirectory(target.spelled)) return {};
    return target;
  }
  Folder folder_;
  PinnedFolder parent_;
  PinnedFolder startup_;
};

inline bool IsSingleRegularFile(HANDLE file) {
  BY_HANDLE_FILE_INFORMATION info{};
  return GetFileInformationByHandle(file, &info) &&
      !(info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) &&
      info.nNumberOfLinks == 1;
}

inline std::string ReadRegularFile(const Path& path) {
  const HANDLE file = CreateFileW(path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return {};
  char bytes[4097];
  DWORD count = 0;
  const bool ok = IsSingleRegularFile(file) &&
      ReadFile(file, bytes, sizeof(bytes), &count, nullptr) && count <= 4096;
  CloseHandle(file);
  return ok ? std::string(bytes, count) : std::string{};
}

inline std::string Read(const Folder& location, const wchar_t* name) {
  const StartupFolderAccess folder(location, false);
  return folder.Valid() ? ReadRegularFile(folder.Child(name)) : std::string{};
}

inline std::string Read(const wchar_t* name) {
  return Read(StartupFolder(), name);
}

inline bool Write(const Folder& location, const wchar_t* name, std::string_view bytes) {
  const StartupFolderAccess folder(location, true);
  if (!folder.Valid()) return false;
  const Path destination = folder.Child(name);
  const HANDLE existing = CreateFileW(destination.c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (existing == INVALID_HANDLE_VALUE) {
    if (GetLastError() != ERROR_FILE_NOT_FOUND) return false;
  } else {
    const bool regular = IsSingleRegularFile(existing);
    CloseHandle(existing);
    if (!regular) return false;
  }
  static std::atomic_uint sequence{0};
  const auto temp_name = std::wstring(name) + L"." +
      std::to_wstring(GetCurrentProcessId()) + L"." +
      std::to_wstring(GetTickCount64()) + L"." +
      std::to_wstring(sequence++) + L".tmp";
  const Path temporary = folder.Child(temp_name.c_str());
  const HANDLE file = CreateFileW(temporary.c_str(), GENERIC_WRITE, 0, nullptr,
      CREATE_NEW, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const DWORD size = static_cast<DWORD>(bytes.size());
  const bool ok = WriteFile(file, bytes.data(), size, &written, nullptr) &&
                  written == size && FlushFileBuffers(file);
  CloseHandle(file);
  const bool committed = ok && MoveFileExW(temporary.c_str(),
      destination.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
  if (!committed) DeleteFileW(temporary.c_str());
  return committed;
}

inline bool Write(const wchar_t* name, std::string_view bytes) {
  return Write(StartupFolder(), name, bytes);
}

enum class Language { hans, hant, en };

inline std::optional<Language> ParseLanguage(std::string_view text) {
  if (text == "zh-Hans") return Language::hans;
  if (text == "zh-Hant") return Language::hant;
  if (text == "en") return Language::en;
  return {};
}

inline Language SystemLanguage() {
  const auto language = GetUserDefaultUILanguage();
  if (PRIMARYLANGID(language) != LANG_CHINESE) return Language::en;
  return language == 0x0404 || language == 0x0c04 || language == 0x1404
      ? Language::hant : Language::hans;
}

template <typename Visitor>
bool VisitFields(std::string_view bytes, Visitor visitor) {
  if (bytes.empty() || bytes.size() > 4096 ||
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, bytes.data(),
                          static_cast<int>(bytes.size()), nullptr, 0) == 0 ||
      bytes.find('\0') != std::string_view::npos) return false;
  if (bytes.substr(0, 3) == "\xef\xbb\xbf") bytes.remove_prefix(3);
  while (!bytes.empty()) {
    const size_t newline = bytes.find('\n');
    auto line = bytes.substr(0, newline);
    if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
    const size_t separator = line.find('=');
    if (separator != std::string_view::npos &&
        !visitor(line.substr(0, separator), line.substr(separator + 1))) {
      return false;
    }
    if (newline == std::string_view::npos) break;
    bytes.remove_prefix(newline + 1);
  }
  return true;
}

struct Preferences {
  std::optional<Language> language;
  std::optional<bool> start_minimized;
};

inline Preferences ParsePreferences(std::string_view text) {
  Preferences result;
  bool schema = false, language_seen = false, minimized_seen = false;
  const bool valid = VisitFields(text, [&](auto key, auto value) {
    if (key == "schema") {
      if (schema || value != "1") return false;
      schema = true;
    } else if (key == "language") {
      result.language = language_seen ? std::nullopt : ParseLanguage(value);
      language_seen = true;
    } else if (key == "startMinimized") {
      if (!minimized_seen && (value == "0" || value == "1"))
        result.start_minimized = value == "1";
      else
        result.start_minimized.reset();
      minimized_seen = true;
    }
    return true;
  });
  return valid && schema ? result : Preferences{};
}
}  // namespace loading_record
