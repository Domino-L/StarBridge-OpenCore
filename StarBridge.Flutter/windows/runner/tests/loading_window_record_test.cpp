#include "../loading_window_record.h"
#include "../loading_window.h"
#include "../main_window_placement.h"

#include <iostream>

namespace {
bool Check(bool value, const char* message) {
  if (!value) std::cerr << message << '\n';
  return value;
}
bool CheckSymbolicLink(const std::filesystem::path& link,
                       const std::filesystem::path& target, DWORD flags,
                       const loading_record::Folder& folder, const wchar_t* name,
                       const std::string& original, const std::string& replacement,
                       const std::filesystem::path& target_file) {
  if (!CreateSymbolicLinkW(link.c_str(), target.c_str(),
                           flags | SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE)) {
    const DWORD error = GetLastError();
    std::cerr << "Cannot create symbolic link for fixture, Win32 " << error << '\n';
    if (error == ERROR_PRIVILEGE_NOT_HELD || error == ERROR_NOT_SUPPORTED ||
        error == ERROR_INVALID_FUNCTION || error == ERROR_ACCESS_DENIED ||
        error == ERROR_INVALID_PARAMETER) {
      std::cerr << "SKIP: symbolic links require filesystem and sandbox support "
                   "and Developer Mode or SeCreateSymbolicLinkPrivilege.\n";
      return true;
    }
    return false;
  }
  bool ok = Check(loading_record::Read(folder, name).empty(), "reject linked record read");
  ok &= Check(!loading_record::Write(folder, name, replacement), "reject linked record write");
  ok &= Check(loading_record::ReadRegularFile(target_file) == original,
              "linked target remains unchanged");
  const DWORD attributes = GetFileAttributesW(link.c_str());
  ok &= Check(attributes != INVALID_FILE_ATTRIBUTES &&
              (attributes & FILE_ATTRIBUTE_REPARSE_POINT), "preserve link");
  ok &= Check(flags ? RemoveDirectoryW(link.c_str()) : DeleteFileW(link.c_str()),
              "remove only the test link");
  return ok;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc != 2) return 2;
  using loading_record::Language;
  using loading_record::ParsePreferences;
  const auto parsed = ParsePreferences(
      "\xef\xbb\xbf" "schema=1\r\nlanguage=zh-Hant\r\nstartMinimized=1\nfuture=field\n");
  bool ok = Check(parsed.language == Language::hant && parsed.start_minimized == true,
                  "parse UTF-8, CRLF, and unknown fields");
  const auto invalid = ParsePreferences("schema=1\nlanguage=xyz\nstartMinimized=true\n");
  ok &= Check(!invalid.language && !invalid.start_minimized, "reject unsupported values");
  ok &= Check(!ParsePreferences("schema=2\nlanguage=en\n").language, "require supported schema");
  ok &= Check(!ParsePreferences(std::string(4097, 'a')).language, "bound input size");
  ok &= Check(!ParsePreferences("schema=1\nlanguage=en\n\xff").language, "reject invalid UTF-8");

  using loading_ui::StartupOpenRequest;
  StartupOpenRequest open;
  for (const bool recorded_minimized : {false, true}) {
    const auto stale = ParsePreferences(recorded_minimized
        ? "schema=1\nlanguage=en\nstartMinimized=1\n"
        : "schema=1\nlanguage=en\nstartMinimized=0\n");
    const bool confirmed_minimized = !recorded_minimized;
    ok &= Check(stale.start_minimized == recorded_minimized &&
                loading_ui::WaitForStartupPreferences(true, true),
                "both persisted values wait for current startup preferences");
    ok &= Check(open.StartInTray(confirmed_minimized) == confirmed_minimized,
                "both stale directions use the confirmed startup preference");
  }
  ok &= Check(!loading_ui::WaitForStartupPreferences(true, false) &&
              !loading_ui::WaitForStartupPreferences(false, true),
              "normal startup and the legacy fallback skip the native wait");
  open.Remember();
  open.Remember();
  ok &= Check(open.pending() && !open.StartInTray(true),
              "explicit open survives a minimized startup confirmation");
  ok &= Check(open.Take() && !open.Take() && open.StartInTray(true),
              "coalesced activation is consumed once at presentation");
  open.Remember();
  ok &= Check(open.pending() && open.Take(),
              "an activation during handoff reaches the next presenter");

  const auto placement = main_placement::Parse(
      "schema=1\nleft=-1800\ntop=40\nright=-600\nbottom=740\nmaximized=1\n");
  ok &= Check(placement && placement->maximized, "parse negative monitor coordinates");
  if (placement) {
    const auto moved = main_placement::FitToWorkArea(placement->bounds, {0, 0, 1920, 1040});
    ok &= Check(moved.left == 0 && moved.right == 1200 && moved.top == 40 &&
                moved.bottom == 740, "move offscreen window to visible monitor");
  }
  const auto fit = main_placement::FitToWorkArea({0, 0, 3000, 1500}, {0, 0, 1024, 768});
  ok &= Check(fit.right == 1024 && fit.bottom == 768, "clamp to a smaller monitor");
  // First launch (no saved position): the default window is 1280x720 DIP at
  // (10,10), scaled by the monitor DPI, then fitted into that monitor's work area.
  const auto first_small = main_placement::FitToWorkArea({10, 10, 1290, 730}, {0, 0, 1024, 728});
  ok &= Check(first_small.left == 0 && first_small.top == 8 && first_small.right == 1024 && first_small.bottom == 728,
              "first launch on 1024x768 with a 40 px taskbar fits the work area");
  const auto scaled = main_placement::FitToWorkArea({15, 15, 1935, 1095}, {0, 0, 1920, 1032});
  ok &= Check(scaled.left == 0 && scaled.top == 0 && scaled.right == 1920 && scaled.bottom == 1032,
              "first launch on 1080p at 150 % stays above the taskbar");
  const auto roomy = main_placement::FitToWorkArea({10, 10, 1290, 730}, {0, 0, 1920, 1040});
  ok &= Check(roomy.left == 10 && roomy.top == 10 && roomy.right == 1290 && roomy.bottom == 730,
              "first launch on a large screen keeps the default size and position");
  ok &= Check(!main_placement::Parse(
      "schema=1\nleft=10\ntop=0\nright=5\nbottom=10\nmaximized=0\n"), "reject inverted bounds");

  // The build system supplies a scratch directory. Never resolve LocalAppData.
  namespace fs = std::filesystem;
  const auto scratch = fs::absolute(argv[1]) / (L"loading-record-" +
      std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64()));
  std::error_code error;
  if (!fs::create_directory(scratch, error)) return 2;
  const auto path = scratch / L"StarBridge" / L"Startup";
  const loading_record::Folder folder{path, path};
  const wchar_t* name = L"loading-window.txt";
  const std::string first = "schema=1\nlanguage=en\nstartMinimized=0\n";
  const std::string second = "schema=1\nlanguage=zh-Hans\nstartMinimized=1\n";
  ok &= Check(loading_record::Write(folder, name, first), "write in scratch root");
  const auto marker = path / name;
  const HANDLE held = CreateFileW(marker.c_str(), GENERIC_READ, FILE_SHARE_READ,
      nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  ok &= Check(held != INVALID_HANDLE_VALUE, "pin original record against replacement");
  if (held != INVALID_HANDLE_VALUE) {
    ok &= Check(!loading_record::Write(folder, name, second),
                "a failed rename must not overwrite the existing record");
    CloseHandle(held);
  }
  ok &= Check(loading_record::ReadRegularFile(marker) == first, "failed rename keeps original bytes");
  ok &= Check(loading_record::Write(folder, name, second) &&
              loading_record::ReadRegularFile(marker) == second, "replace record atomically");
  for (const auto& entry : fs::directory_iterator(path))
    ok &= Check(entry.path().filename() == name, "no temporary files remain");
  const auto target = scratch / L"target" / L"Startup";
  const loading_record::Folder target_folder{target, target};
  const auto target_file = target / name;
  ok &= Check(loading_record::Write(target_folder, name, first), "write link target");
  const auto remove = [&](const fs::path& fixture) {
    error.clear();
    return Check(fs::remove(fixture, error), "remove a fixture");
  };

  ok &= remove(marker);
  ok &= CheckSymbolicLink(marker, target_file, 0, folder, name, first, second, target_file);
  if (CreateHardLinkW(marker.c_str(), target_file.c_str(), nullptr)) {
    ok &= Check(loading_record::Read(folder, name).empty(), "reject hard link read");
    ok &= Check(!loading_record::Write(folder, name, second), "reject hard link write");
    ok &= remove(marker);
    ok &= Check(loading_record::ReadRegularFile(target_file) == first,
                "preserve hard link target bytes");
  } else {
    const DWORD failure = GetLastError();
    std::cerr << "Cannot create hard link for fixture, Win32 " << failure << '\n';
    ok &= failure == ERROR_NOT_SUPPORTED || failure == ERROR_INVALID_FUNCTION;
  }
  ok &= remove(path);
  ok &= CheckSymbolicLink(path, target, SYMBOLIC_LINK_FLAG_DIRECTORY,
                        folder, name, first, second, target_file);
  ok &= remove(path.parent_path());
  ok &= CheckSymbolicLink(path.parent_path(), target.parent_path(), SYMBOLIC_LINK_FLAG_DIRECTORY,
                        folder, name, first, second, target_file);
  ok &= remove(target_file);
  ok &= remove(target);
  ok &= remove(target.parent_path());
  fs::remove(scratch, error);
  return ok ? 0 : 1;
}
