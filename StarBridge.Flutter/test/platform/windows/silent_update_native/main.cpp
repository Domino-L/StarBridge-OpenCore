#include <windows.h>
#include <filesystem>
#include <iostream>
#include "../../../../windows/runner/installed_update_entry.h"
#include "../../../../windows/runner/silent_update_exit.h"

int main() {
  int passed = 0;
  const auto check = [&](bool value) { if (!value) throw std::runtime_error("silent native regression"); ++passed; };
  check(silent_update_exit::Begin());
  check(WaitForSingleObject(silent_update_exit::Event(), 0) == WAIT_TIMEOUT);
  HANDLE observer{};
  check(DuplicateHandle(GetCurrentProcess(), silent_update_exit::Event(), GetCurrentProcess(), &observer,
      0, FALSE, DUPLICATE_SAME_ACCESS));
  silent_update_exit::Revoke();
  check(!silent_update_exit::Begin()); // a later exit cannot revive an old permit
  check(WaitForSingleObject(observer, 0) == WAIT_OBJECT_0);
  CloseHandle(silent_update_exit::Event()); silent_update_exit::Event() = nullptr;
  check(WaitForSingleObject(observer, 0) == WAIT_OBJECT_0); // survives sender exit
  CloseHandle(observer);
  wchar_t temp[MAX_PATH]{};
  check(GetTempPathW(MAX_PATH, temp) != 0);
  const auto root = std::filesystem::path(temp) / (L"starbridge-silent-native-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64()));
  check(std::filesystem::create_directory(root));
  const auto installation = (root / L"client").wstring();
  const auto lock_path = installation + L".starbridge-update.lock";
  check(installed_update_entry::AllowsStart(installation, false));
  check(!std::filesystem::exists(lock_path)); // ordinary startup never creates an update artifact
  HANDLE helper = CreateFileW(lock_path.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  check(helper != INVALID_HANDLE_VALUE);
  check(!installed_update_entry::AllowsStart(installation, false));
  check(installed_update_entry::AllowsStart(installation, true));
  CloseHandle(helper);
  check(installed_update_entry::AllowsStart(installation, false)); // dead helper, file survives
  std::filesystem::remove(lock_path); std::filesystem::remove(root);
  std::cout << "Silent native review: " << passed << " passed, 0 failed.\n";
}
