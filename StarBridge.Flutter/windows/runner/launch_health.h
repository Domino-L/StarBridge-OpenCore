#pragma once

#include <windows.h>
#include <algorithm>
#include <filesystem>
#include <regex>
#include <string>
#include <vector>
#include <array>

// This record is intentionally canonical ASCII JSON (see InstalledLaunchHealth).
// A parsed record only permits counting. The managed/helper boundary independently
// checks ownership, signatures, registration, journal and the durable attempt cap.
namespace launch_health {
inline std::wstring installation;
inline int this_launch = -1;
inline std::string this_workspace, this_nonce;
struct Record {
  std::string version, workspace, nonce;
  int failures = 0, healthy = 0, launch = 0, attempts = 0;
  long long installed = 0;
  bool pending = false, blocked = false, retired = false;
};
class RecordLock {
 public:
  explicit RecordLock(const std::string& workspace) {
    const auto name = L"Local\\StarBridge.LaunchHealth." + std::wstring(workspace.begin(), workspace.end());
    mutex_ = CreateMutexW(nullptr, FALSE, name.c_str());
    if (mutex_) {
      const auto result = WaitForSingleObject(mutex_, 100);
      owned_ = result == WAIT_OBJECT_0 || result == WAIT_ABANDONED;
    }
  }
  ~RecordLock() { if (owned_) ReleaseMutex(mutex_); if (mutex_) CloseHandle(mutex_); }
  explicit operator bool() const { return owned_; }
  RecordLock(const RecordLock&) = delete;
  RecordLock& operator=(const RecordLock&) = delete;
 private:
  HANDLE mutex_ = nullptr;
  bool owned_ = false;
};
inline bool Plain(const std::filesystem::path& path) {
  for (auto part = path; !part.empty();) {
    const auto attributes = GetFileAttributesW(part.c_str());
    if (attributes != INVALID_FILE_ATTRIBUTES &&
        (attributes & FILE_ATTRIBUTE_REPARSE_POINT)) return false;
    const auto parent = part.parent_path();
    if (parent == part) break;
    part = parent;
  }
  return true;
}
inline std::string ReadText(const std::filesystem::path& path, DWORD maximum) {
  if (!Plain(path)) return {};
  const auto file = CreateFileW(path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return {};
  LARGE_INTEGER length{};
  std::string text;
  if (GetFileSizeEx(file, &length) && length.QuadPart > 0 &&
      length.QuadPart <= maximum) {
    text.resize(static_cast<size_t>(length.QuadPart));
    DWORD read = 0;
    if (!ReadFile(file, text.data(), static_cast<DWORD>(text.size()), &read,
                  nullptr) || read != text.size()) text.clear();
  }
  CloseHandle(file);
  return text;
}
inline bool SameVersion(const std::string& left, const std::string& right) {
  const auto parse = [](const std::string& value, std::array<int, 4>& parts) {
    size_t component = 0;
    bool digit = false;
    for (const auto c : value) {
      if (c == '.') {
        if (!digit || ++component >= parts.size()) return false;
        digit = false;
      } else {
        if (c < '0' || c > '9' || parts[component] > 6553) return false;
        parts[component] = parts[component] * 10 + c - '0';
        if (parts[component] > 65535) return false;
        digit = true;
      }
    }
    return digit && component >= 2;
  };
  std::array<int, 4> first{}, second{};
  return parse(left, first) && parse(right, second) && first == second;
}
inline bool Read(Record& value) {
  const auto text = ReadText(std::filesystem::path(installation) / L"launch-health.json", 2048);
  static const std::regex pattern(
      R"sb(\{"schemaVersion":1,"version":"([0-9.]{3,40})","workspace":"([a-f0-9]{32})","nonce":"([A-Fa-f0-9]{64})","failures":([0-3]),"healthyStarts":([0-3]),"installedAt":([0-9]{1,12}),"launch":([0-9]{1,9}),"pending":(true|false),"blocked":(true|false),"attempts":([0-2]),"retired":(true|false)\})sb");
  std::smatch match;
  if (!std::regex_match(text, match, pattern)) return false;
  value.version = match[1]; value.workspace = match[2]; value.nonce = match[3];
  value.failures = std::stoi(match[4]); value.healthy = std::stoi(match[5]);
  value.installed = std::stoll(match[6]); value.launch = std::stoi(match[7]);
  value.pending = match[8] == "true"; value.blocked = match[9] == "true";
  value.attempts = std::stoi(match[10]);
  value.retired = match[11] == "true";
  FILETIME now{}; GetSystemTimeAsFileTime(&now);
  ULARGE_INTEGER ticks{}; ticks.LowPart = now.dwLowDateTime; ticks.HighPart = now.dwHighDateTime;
  const auto unix_now = static_cast<long long>(ticks.QuadPart / 10000000ULL) - 11644473600LL;
  return SameVersion(value.version, STARBRIDGE_PRODUCT_VERSION) && value.installed > 0 && value.installed <= unix_now + 300;
}
inline bool Write(const Record& value) {
  const auto path = std::filesystem::path(installation) / L"launch-health.json";
  const auto temporary = path.wstring() + L"." + std::to_wstring(GetCurrentProcessId()) + L".tmp";
  if (!Plain(path) || !Plain(temporary)) return false;
  const std::string text = "{\"schemaVersion\":1,\"version\":\"" + value.version +
      "\",\"workspace\":\"" + value.workspace + "\",\"nonce\":\"" + value.nonce +
      "\",\"failures\":" + std::to_string(value.failures) +
      ",\"healthyStarts\":" + std::to_string(value.healthy) +
      ",\"installedAt\":" + std::to_string(value.installed) +
      ",\"launch\":" + std::to_string(value.launch) +
      ",\"pending\":" + (value.pending ? "true" : "false") +
      ",\"blocked\":" + (value.blocked ? "true" : "false") +
      ",\"attempts\":" + std::to_string(value.attempts) +
      ",\"retired\":" + (value.retired ? "true" : "false") + "}";
  const auto file = CreateFileW(temporary.c_str(), GENERIC_WRITE, 0, nullptr,
      CREATE_NEW, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_WRITE_THROUGH, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const bool stored = WriteFile(file, text.data(), static_cast<DWORD>(text.size()),
      &written, nullptr) && written == text.size() && FlushFileBuffers(file);
  CloseHandle(file);
  const bool published = stored && MoveFileExW(temporary.c_str(), path.c_str(),
      MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
  if (!published) DeleteFileW(temporary.c_str()); // only the file we just created
  return published;
}
inline DWORD CompletePreflight(HANDLE confirmation, DWORD waited, DWORD code) {
  if (waited == WAIT_OBJECT_0 && code == 10 && SetEvent(confirmation)) return 10;
  ResetEvent(confirmation);
  return 0;
}
inline bool CountPending(Record& value) {
  if (value.launch >= 999999999) return false;
  value.failures = (std::min)(3, value.failures + 1);
  ++value.launch; value.pending = true;
  if (!Write(value)) return false;
  this_launch = value.launch; this_workspace = value.workspace; this_nonce = value.nonce;
  return true;
}
inline DWORD ManagedPreflight(const std::wstring& root) {
  const auto host = std::filesystem::path(installation) / L"native_host" / L"StarBridge.NativeHost.exe";
  if (!Plain(host) || !Plain(root)) return 0;
  FILETIME created{}, exited{}, kernel{}, user{};
  if (!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user)) return 0;
  ULARGE_INTEGER time{}; time.LowPart = created.dwLowDateTime; time.HighPart = created.dwHighDateTime;
  const auto ticks = time.QuadPart + 504911232000000000ULL;
  const auto name = L"Local\\StarBridge.HealthHandoff." + std::to_wstring(GetCurrentProcessId()) + L"." + std::to_wstring(ticks);
  const auto confirmation = CreateEventW(nullptr, TRUE, FALSE, name.c_str());
  if (!confirmation) return 0;
  auto command = L"\"" + host.wstring() + L"\" --launch-health \"" + root +
      L"\" " + std::to_wstring(GetCurrentProcessId());
  STARTUPINFOW start{}; start.cb = sizeof(start);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(host.c_str(), command.data(), nullptr, nullptr, FALSE,
      CREATE_NO_WINDOW, nullptr, installation.c_str(), &start, &process)) {
    CloseHandle(confirmation); return 0;
  }
  CloseHandle(process.hThread);
  // Only a receipt received inside this wait authorizes the helper to move.
  // Timeout leaves the retained helper event unsignaled, even after normal exit.
  DWORD code = 0;
  const auto waited = WaitForSingleObject(process.hProcess, 150000);
  if (waited == WAIT_OBJECT_0)
    GetExitCodeProcess(process.hProcess, &code);
  code = CompletePreflight(confirmation, waited, code);
  CloseHandle(confirmation);
  CloseHandle(process.hProcess);
  return code;
}
inline void RepairMissing() {
  // S2 committed -> receipt gap. This is discovery only: a matching text fragment
  // never authorizes a move or creates a health record without managed validation.
  const auto parent = std::filesystem::path(installation).parent_path();
  WIN32_FIND_DATAW entry{};
  const auto search = FindFirstFileW((parent / L".starbridge-installed-update-*").c_str(), &entry);
  if (search == INVALID_HANDLE_VALUE) return;
  std::vector<std::wstring> candidates;
  do {
    if (!(entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
        (entry.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) continue;
    const std::wstring name(entry.cFileName);
    if (!std::regex_match(name, std::wregex(L"\\.starbridge-installed-update-[a-f0-9]{32}"))) continue;
    const auto root = parent / name;
    const auto state = ReadText(root / L"installed-state.json", 8192);
    const auto plan = ReadText(root / L"installed-plan.json", 16384);
    std::smatch version;
    static const std::regex version_field(R"sb("version":"([0-9.]{3,40})")sb");
    if (state.find("\"phase\":\"committed\"") != std::string::npos &&
        std::regex_search(state, version, version_field) && SameVersion(version[1], STARBRIDGE_PRODUCT_VERSION) &&
        plan.find("\"silent\":true") != std::string::npos) candidates.push_back(root.wstring());
  } while (FindNextFileW(search, &entry));
  FindClose(search);
  if (candidates.size() == 1) ManagedPreflight(candidates[0]);
}
// Caller owns the workspace record lock. Bound even failures before managed
// bootstrap/helper starts; managed independently proves retry eligibility.
inline bool ReservePreflight(Record& value) {
  if (value.retired || (value.failures < 2 && !value.blocked) || value.attempts >= 2) return false;
  ++value.attempts;
  return Write(value);
}
// Call only after owning the singleton mutex, before even constructing splash.
inline bool BeforeEngine() noexcept {
  try {
    wchar_t executable[32768]{};
    const auto length = GetModuleFileNameW(nullptr, executable, 32768);
    if (!length || length == 32768) return false;
    installation = std::filesystem::path(executable).parent_path().wstring();
    Record value;
    if (!Read(value)) {
      if (GetFileAttributesW((std::filesystem::path(installation) / L"launch-health.json").c_str()) != INVALID_FILE_ATTRIBUTES)
        return false; // malformed/stale records fail open, never replaced
      RepairMissing();
      if (!Read(value)) return false;
    }
    bool recover = false;
    {
      const auto workspace = value.workspace;
      RecordLock gate(workspace);
      if (!gate || !Read(value) || value.workspace != workspace || value.retired) return false;
      // Managed preflight admits retry only for verified, unmoved trees with no
      // durable rollback authorization. Cap preflight itself across power loss.
      recover = ReservePreflight(value);
    }
    if (recover) {
      const auto root = std::filesystem::path(installation).parent_path() /
          (L".starbridge-installed-update-" + std::wstring(value.workspace.begin(), value.workspace.end()));
      if (ManagedPreflight(root.wstring()) == 10) return true;
    }
    const auto workspace = value.workspace;
    RecordLock gate(workspace);
    if (!gate || !Read(value) || value.workspace != workspace || value.retired) return false;
    CountPending(value);
  } catch (...) { }
  return false;
}
// This is called at explicit user-exit confirmation, never at process teardown.
inline void NormalUserExit() noexcept {
  try {
    if (this_launch < 0) return;
    // Bounded retries cover a managed read/atomic replacement or a brief mutex
    // holder. Always re-read under the SAME workspace lock on every attempt.
    for (int attempt = 0; attempt < 6; ++attempt) {
      {
        RecordLock gate(this_workspace);
        Record value;
        if (gate && Read(value)) {
          if (value.workspace != this_workspace || value.nonce != this_nonce ||
              value.launch != this_launch || !value.pending) return;
          value.failures = (std::max)(0, value.failures - 1); value.pending = false;
          if (Write(value)) return;
        }
      }
      if (attempt < 5) Sleep(40);
    }
  } catch (...) { }
}
inline void SessionMessage(UINT message, WPARAM wparam) noexcept {
  if (message == WM_ENDSESSION && wparam == TRUE) NormalUserExit();
}
}  // namespace launch_health
