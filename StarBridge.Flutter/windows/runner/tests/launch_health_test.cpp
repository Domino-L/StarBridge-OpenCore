#include "launch_health.h"
#include <chrono>
#include <iostream>
#include <stdexcept>
#include <thread>

using namespace launch_health;
namespace {
int passed = 0;
void Check(bool value, const char* label) {
  if (!value) throw std::runtime_error(label);
  ++passed;
}
Record Current() { Record value; Check(Read(value), "read native record"); return value; }
void Begin() {
  auto value = Current();
  RecordLock gate(value.workspace);
  Check(static_cast<bool>(gate) && CountPending(value), "begin actual pending launch");
}
}
int main() {
  std::filesystem::path root;
  try {
    wchar_t temp[32768]{};
    Check(GetTempPathW(32768, temp) != 0, "temporary fixture path");
    root = std::filesystem::path(temp) / (L"starbridge-health-native-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64()));
    std::filesystem::create_directories(root);
    installation = root.wstring();
    Record value;
    value.version = "0.7.5"; value.workspace = std::string(32, 'a'); value.nonce = std::string(64, 'A');
    value.installed = std::chrono::duration_cast<std::chrono::seconds>(std::chrono::system_clock::now().time_since_epoch()).count();
    Check(Write(value), "initial record");
    for (int i = 0; i < 2; ++i) {
      Begin();
      SessionMessage(WM_QUERYENDSESSION, TRUE);
      Check(Current().pending, "shutdown query is not an exit");
      SessionMessage(WM_ENDSESSION, FALSE);
      Check(Current().pending, "cancelled shutdown retains crash detection");
      SessionMessage(WM_ENDSESSION, TRUE);
      Check(Current().failures == 0 && !Current().pending, "confirmed logoff/restart withdraws this launch");
    }
    Begin(); Begin();
    Check(Current().failures == 2, "crash launches still reach threshold");
    NormalUserExit();
    Check(Current().failures == 1, "normal exit preserves previous real crash");
    Begin();
    auto foreign = Current(); foreign.workspace = std::string(32, 'b');
    Check(Write(foreign), "replace workspace"); NormalUserExit();
    Check(Current().pending, "same sequence from another workspace is untouched");
    foreign.workspace = this_workspace; foreign.nonce = std::string(64, 'B');
    Check(Write(foreign), "replace nonce"); NormalUserExit();
    Check(Current().pending, "same workspace/sequence from another nonce is untouched");
    foreign.nonce = this_nonce; ++foreign.launch;
    Check(Write(foreign), "replace launch"); NormalUserExit();
    Check(Current().pending, "new launch sequence is untouched");
    --foreign.launch; Check(Write(foreign), "restore identity");
    const auto path = root / L"launch-health.json";
    const auto blocker = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    Check(blocker != INVALID_HANDLE_VALUE, "inject sharing conflict");
    std::thread release([blocker] { Sleep(140); CloseHandle(blocker); });
    NormalUserExit(); release.join();
    Check(!Current().pending, "withdrawal retries sharing conflict");
    Begin();
    const auto ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    std::thread holder([ready] { RecordLock gate(this_workspace); SetEvent(ready); Sleep(180); });
    WaitForSingleObject(ready, INFINITE); NormalUserExit(); holder.join(); CloseHandle(ready);
    Check(!Current().pending, "withdrawal retries shared mutex conflict");
    Begin();
    const auto pinned = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    Check(pinned != INVALID_HANDLE_VALUE, "persistent sharing conflict");
    const auto started = GetTickCount64(); NormalUserExit();
    Check(GetTickCount64() - started < 2000, "withdrawal is bounded"); CloseHandle(pinned);
    Check(Current().pending, "failed withdrawal keeps recoverable record");
    NormalUserExit(); Check(!Current().pending, "later withdrawal remains idempotent");
    const auto confirmation = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    Check(CompletePreflight(confirmation, WAIT_TIMEOUT, 10) == 0 && WaitForSingleObject(confirmation, 0) == WAIT_TIMEOUT, "timeout cannot authorize late helper");
    Check(CompletePreflight(confirmation, WAIT_OBJECT_0, 10) == 10 && WaitForSingleObject(confirmation, 0) == WAIT_OBJECT_0, "in-budget receipt explicitly authorizes helper");
    Check(CompletePreflight(confirmation, WAIT_TIMEOUT, 10) == 0 && WaitForSingleObject(confirmation, 0) == WAIT_TIMEOUT, "continued startup invalidates prior authorization");
    CloseHandle(confirmation);
    auto retry = Current(); retry.failures = 2; retry.attempts = 0;
    {
      RecordLock gate(retry.workspace);
      Check(ReservePreflight(retry) && Current().attempts == 1, "first preflight is durable before managed handoff");
      retry = Current();
      Check(ReservePreflight(retry) && Current().attempts == 2, "pre-authorization failure permits one native retry");
      retry = Current();
      Check(!ReservePreflight(retry) && Current().attempts == 2, "third preflight refused across record reload");
    }
    std::filesystem::remove_all(root);
    std::cout << "SUMMARY NATIVEHEALTH passed=" << passed << " failed=0\n";
    return 0;
  } catch (const std::exception& e) {
    std::cerr << "FAIL native health: " << e.what() << '\n';
    if (!root.empty()) std::filesystem::remove_all(root);
    return 1;
  }
}
