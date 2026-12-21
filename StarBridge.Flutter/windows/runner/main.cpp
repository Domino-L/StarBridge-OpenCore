#include <cwchar>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <string>
#include <thread>

#include "flutter_window.h"
#include "loading_window.h"
#include "utils.h"
#include "launch_health.h"
#include "installed_update_entry.h"

namespace {

constexpr wchar_t kSingleInstanceMutex[] =
    L"Local\\StarBridge.Flutter.Singleton.v1";
constexpr wchar_t kFlutterWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
// The first three are the product names (0.7.3, user 11-07: "SCM \u661f\u6d77\u8230\u6865"). The
// rest stay so a new client still finds and activates an earlier one that runs
// under its old title; the window title is matched, never stored.
constexpr const wchar_t* kWindowTitles[] = {
    L"SCM StarBridge", L"SCM \u661f\u6d77\u8230\u6865",
    L"SCM \u661f\u6d77\u8266\u6a4b",
    L"StarBridge", L"\u661f\u6d77\u8230\u6865", L"\u661f\u6d77\u8266\u6a4b",
    L"starbridge_flutter"};

const wchar_t* ProductWindowTitle() {
  const LANGID language = GetUserDefaultUILanguage();
  if (PRIMARYLANGID(language) != LANG_CHINESE) return kWindowTitles[0];
  switch (language) {
    case 0x0404:
    case 0x0c04:
    case 0x1404:
      return kWindowTitles[2];
    default:
      return kWindowTitles[1];
  }
}
constexpr wchar_t kActivateInstanceMessage[] =
    L"StarBridge.Flutter.ActivateInstance.v1";

bool IsStartupLaunch(const std::vector<std::string>& arguments) {
  return std::any_of(arguments.begin(), arguments.end(), [](std::string value) {
    std::transform(value.begin(), value.end(), value.begin(),
                   [](unsigned char character) {
                     return static_cast<char>(std::tolower(character));
                   });
    return value == "--startup";
  });
}

void ActivateExistingInstance(bool startup_launch) {
  if (startup_launch) {
    return;
  }
  const UINT activate = RegisterWindowMessageW(kActivateInstanceMessage);
  const auto allow_foreground = [](HWND window) {
    DWORD owner = 0;
    GetWindowThreadProcessId(window, &owner);
    if (owner) AllowSetForegroundWindow(owner);
  };
  for (int attempt = 0; attempt < 40; ++attempt) {
    if (const HWND splash = FindWindowW(loading_ui::kWindowClass, nullptr)) {
      allow_foreground(splash);
      DWORD_PTR handled = 0;
      if (SendMessageTimeoutW(splash, activate, 0, 0, SMTO_ABORTIFHUNG,
                              50, &handled) && handled) return;
    }
    for (const auto* title : kWindowTitles) {
      if (const HWND main = FindWindowW(kFlutterWindowClass, title)) {
        allow_foreground(main);
        if (PostMessageW(main, activate, 0, 0)) return;
      }
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const auto launched = GetTickCount64();
  // The helper owns this sharing lock throughout replacement and recovery.
  // A crashed helper releases its handle automatically; an old file is harmless.
  wchar_t image[32768]{};
  const auto image_length = GetModuleFileNameW(nullptr, image, 32768);
  if (!image_length || image_length >= 32768) return EXIT_FAILURE;
  std::wstring install(image, image_length);
  install.resize(install.find_last_of(L"\\/"));
  wchar_t probe[256]{}, nonce[65]{};
  const bool update_probe = GetEnvironmentVariableW(L"STARBRIDGE_UPDATE_READY_PIPE", probe, 256) > 0 &&
      GetEnvironmentVariableW(L"STARBRIDGE_UPDATE_READY_NONCE", nonce, 65) == 64;
  if (!installed_update_entry::AllowsStart(install, update_probe)) return EXIT_SUCCESS;
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  const auto com_result = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const auto uninitialize = [](void*) { CoUninitialize(); };
  const std::unique_ptr<void, decltype(uninitialize)> com_scope(
      SUCCEEDED(com_result) ? reinterpret_cast<void*>(1) : nullptr, uninitialize);

#ifndef NDEBUG
  if (const auto exported = loading_ui::RenderRequestedPreviews()) return *exported;
#endif

  HANDLE single_instance = CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  if (single_instance && GetLastError() == ERROR_ALREADY_EXISTS) {
    const auto arguments = GetCommandLineArguments();
    ActivateExistingInstance(IsStartupLaunch(arguments));
    CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }

  auto command_line_arguments = GetCommandLineArguments();
  if (single_instance && launch_health::BeforeEngine()) {
    if (single_instance) { ReleaseMutex(single_instance); CloseHandle(single_instance); }
    return EXIT_SUCCESS;
  }
  for (const char* own : {"--native-loading-window", "--native-loading-available"}) {
    command_line_arguments.erase(std::remove(command_line_arguments.begin(),
        command_line_arguments.end(), own), command_line_arguments.end());
  }
  const bool startup_launch = IsStartupLaunch(command_line_arguments);
  const auto placement = main_placement::Read();
  wchar_t loading_setting[8]{};
  const bool enabled = !(GetEnvironmentVariableW(L"STARBRIDGE_LOADING_WINDOW",
      loading_setting, ARRAYSIZE(loading_setting)) == 3 &&
      _wcsicmp(loading_setting, L"off") == 0);
  const auto record = enabled
      ? loading_record::ParsePreferences(loading_record::Read(L"loading-window.txt"))
      : loading_record::Preferences{};
  const bool wait_for_startup_preferences =
      loading_ui::WaitForStartupPreferences(enabled, startup_launch);
  const bool show_loading = enabled && !startup_launch;
  const auto* scene = show_loading || wait_for_startup_preferences
      ? loading_ui::ChooseScene() : nullptr;
  loading_ui::Window loading(launched, record.language.value_or(
      loading_record::SystemLanguage()), scene, placement);
  if (show_loading) loading.Show();
  if (loading.active()) command_line_arguments.emplace_back("--native-loading-window");
  // The channel side exists whenever the feature is on, even before the window
  // shows (autostart waits for preferences); Dart only waits on it then.
  if (enabled) command_line_arguments.emplace_back("--native-loading-available");
  if (scene && (loading.active() || wait_for_startup_preferences)) {
    // Read by Dart's HomeScenes.forLaunch; process-local, set before the engine.
    SetEnvironmentVariableW(L"STARBRIDGE_HOME_SCENE", scene->id);
  }

  flutter::DartProject project(L"data");
  // Main window: Skia. With Star Citizen running, the user felt the default
  // renderer still stutter and Skia not (in-game, 11-10); raster per frame was
  // lower on Skia drawing the full look than on Impeller drawing the light
  // look. The menu window has run on Skia since 10-18.
  // STARBRIDGE_MAIN_RENDERER=impeller keeps the default renderer (fallback only;
  // not offered in settings).
  {
    wchar_t renderer[16]{};
    const bool impeller =
        GetEnvironmentVariableW(L"STARBRIDGE_MAIN_RENDERER", renderer, 16) == 8 &&
        _wcsicmp(renderer, L"impeller") == 0;
    if (!impeller) project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, startup_launch, &loading,
                       wait_for_startup_preferences, placement);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(ProductWindowTitle(), origin, size)) {
    if (single_instance) {
      ReleaseMutex(single_instance);
      CloseHandle(single_instance);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance) {
    ReleaseMutex(single_instance);
    CloseHandle(single_instance);
  }
  return EXIT_SUCCESS;
}
