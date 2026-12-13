#include "video_playback_capability.h"
#include <array>
#include <cstdio>
#include <initializer_list>
#include <stdexcept>

namespace {
enum Step {
  kDescribe, kOutput, kOutputDesc, kDevice, kMultithread, kProtect,
  kStartup, kManager, kReset, kDxgi, kLatency, kTexture, kResource,
  kHandle, kShutdown, kStepCount
};
constexpr std::array<const char*, kStepCount> kNames = {
    "adapter QI/GetDesc1", "EnumOutputs", "output GetDesc", "D3D11CreateDevice",
    "QI ID3D10Multithread", "SetMultithreadProtected", "MFStartup",
    "MFCreateDXGIDeviceManager", "ResetDevice", "QI IDXGIDevice2",
    "SetMaximumFrameLatency", "CreateTexture2D", "QI IDXGIResource1",
    "GetSharedHandle", "MFShutdown"};

struct Probe {
  int identity = 0;
  std::array<int, kStepCount> calls{};
  std::array<HRESULT, kStepCount> status{};
  Step null_at = kStepCount;
  Step throw_at = kStepCount;
  bool write_presence = true;
  bool same_adapter = true;
  bool ordered = true;
  int next_step = 0;
  DXGI_ADAPTER_DESC1 description{};

  IDXGIAdapter* adapter() {
    // Identity only. No injected operation dereferences this address.
    return reinterpret_cast<IDXGIAdapter*>(&identity);
  }
  HRESULT Call(Step step) {
    ++calls[step];
    // Shutdown is the only allowed cleanup after any failed/throwing step.
    if (step != kShutdown && next_step++ != static_cast<int>(step))
      ordered = false;
    if (throw_at == step) throw std::runtime_error("injected exception");
    return status[step];
  }
  HRESULT Object(Step step, bool* present) {
    const HRESULT hr = Call(step);
    if (write_presence) *present = null_at != step;
    return hr;
  }
  VideoPlaybackOperations Operations() {
    return {
        [&](IDXGIAdapter* value, DXGI_ADAPTER_DESC1* desc, bool* present) {
          same_adapter = same_adapter && value == adapter();
          *desc = description;
          return Object(kDescribe, present);
        },
        [&](IDXGIAdapter* value, bool* present) {
          same_adapter = same_adapter && value == adapter();
          return Object(kOutput, present);
        },
        [&]() { return Call(kOutputDesc); },
        [&](IDXGIAdapter* value, bool* present) {
          same_adapter = same_adapter && value == adapter();
          return Object(kDevice, present);
        },
        [&](bool* present) { return Object(kMultithread, present); },
        [&]() { Call(kProtect); },
        [&]() { return Call(kStartup); },
        [&]() { return Call(kShutdown); },
        [&](bool* present) { return Object(kManager, present); },
        [&]() { return Call(kReset); },
        [&](bool* present) { return Object(kDxgi, present); },
        [&]() { return Call(kLatency); },
        [&](bool* present) { return Object(kTexture, present); },
        [&](bool* present) { return Object(kResource, present); },
        [&](HANDLE* handle) {
          const HRESULT hr = Call(kHandle);
          if (write_presence)
            *handle = null_at == kHandle ? nullptr : static_cast<HANDLE>(&identity);
          return hr;
        }};
  }
  bool Run() { return VideoPlaybackSupported(adapter(), Operations()); }
  bool StoppedAt(Step step) const {
    for (int i = 0; i < kShutdown; ++i) {
      if (calls[i] != (i <= static_cast<int>(step) ? 1 : 0)) return false;
    }
    const bool mf_started = step > kStartup && SUCCEEDED(status[kStartup]);
    return calls[kShutdown] == (mf_started ? 1 : 0) && same_adapter && ordered;
  }
};
}  // namespace

int main() {
  int failures = 0;
  int checks = 0;
  const auto check = [&](bool ok, const char* name) {
    ++checks;
    std::printf("%s|%s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++failures;
  };
  const auto check_stop = [&](Probe& probe, Step step, const char* mode) {
    char name[160]{};
    std::snprintf(name, sizeof(name), "%s: %s rejects", kNames[step], mode);
    check(!probe.Run(), name);
    std::snprintf(name, sizeof(name), "%s: %s stops later calls and pairs MF",
                  kNames[step], mode);
    check(probe.StoppedAt(step), name);
  };

  Probe null_adapter;
  check(!VideoPlaybackSupported(nullptr, null_adapter.Operations()), "null adapter");
  check(null_adapter.calls == std::array<int, kStepCount>{},
        "null adapter invokes no operation");
  check(!VideoPlaybackSupported(nullptr), "real overload rejects null adapter");

  // Every HRESULT-producing probe call, including each substep of steps 2-9.
  for (Step step : {kDescribe, kOutput, kOutputDesc, kDevice, kMultithread,
                    kStartup, kManager, kReset, kDxgi, kLatency, kTexture,
                    kResource, kHandle}) {
    Probe probe;
    probe.status[step] = E_FAIL;
    check_stop(probe, step, "HRESULT failure");
  }
  // Every object/handle-producing call: S_OK is insufficient without presence.
  for (Step step : {kDescribe, kOutput, kDevice, kMultithread, kManager,
                    kDxgi, kTexture, kResource, kHandle}) {
    Probe probe;
    probe.null_at = step;
    check_stop(probe, step, "S_OK with null");
  }
  // Resetting the output presence flag must prevent stale success propagation.
  for (Step step : {kDescribe, kOutput, kDevice, kMultithread, kManager,
                    kDxgi, kTexture, kResource, kHandle}) {
    Probe probe;
    auto operations = probe.Operations();
    // Stop writing presence only at this call; prior operations must succeed.
    const auto suppress = [&](Step current) {
      probe.write_presence = current != step;
    };
    const auto describe = operations.describe;
    operations.describe = [&](IDXGIAdapter* value, DXGI_ADAPTER_DESC1* desc,
                              bool* present) {
      suppress(kDescribe);
      return describe(value, desc, present);
    };
    const auto output = operations.first_output;
    operations.first_output = [&](IDXGIAdapter* value, bool* present) {
      suppress(kOutput);
      return output(value, present);
    };
    const auto device = operations.create_device;
    operations.create_device = [&](IDXGIAdapter* value, bool* present) {
      suppress(kDevice);
      return device(value, present);
    };
    const auto wrap = [&](Step current, VideoPlaybackOperations::ObjectOperation op) {
      return [&, current, op](bool* present) {
        suppress(current);
        return op(present);
      };
    };
    operations.query_multithread = wrap(kMultithread, operations.query_multithread);
    operations.create_manager = wrap(kManager, operations.create_manager);
    operations.query_dxgi_device = wrap(kDxgi, operations.query_dxgi_device);
    operations.create_texture = wrap(kTexture, operations.create_texture);
    operations.query_resource = wrap(kResource, operations.query_resource);
    const auto handle = operations.shared_handle;
    operations.shared_handle = [&](HANDLE* result) {
      suppress(kHandle);
      return handle(result);
    };
    check(!VideoPlaybackSupported(probe.adapter(), operations),
          "unwritten pointer presence rejects");
    check(probe.StoppedAt(step), "unwritten presence stops later calls");
  }

  Probe software;
  software.description.Flags = DXGI_ADAPTER_FLAG_SOFTWARE;
  check_stop(software, kDescribe, "SOFTWARE flag");
  Probe no_adapter_interface;
  no_adapter_interface.status[kDescribe] = E_NOINTERFACE;
  check_stop(no_adapter_interface, kDescribe, "adapter QI failure");
  Probe basic;
  basic.description.VendorId = 0x1414;
  basic.description.DeviceId = 0x8C;
  check_stop(basic, kDescribe, "Basic Render Driver");
  Probe output_s_false;
  output_s_false.status[kOutput] = S_FALSE;
  check_stop(output_s_false, kOutput, "S_FALSE");

  Probe success;
  check(success.Run(), "all steps succeed");
  bool once = success.same_adapter && success.ordered;
  for (int count : success.calls) once = once && count == 1;
  check(once, "success calls all operations once in order on same adapter");
  Probe shutdown_failure;
  shutdown_failure.status[kShutdown] = E_FAIL;
  check(!shutdown_failure.Run(), "MFShutdown failure rejects");
  check(shutdown_failure.calls[kShutdown] == 1, "failed shutdown is not retried");

  for (int i = 0; i < kStepCount; ++i) {
    Probe probe;
    const auto step = static_cast<Step>(i);
    probe.throw_at = step;
    check(!probe.Run(), "exception fails closed");
    if (step == kShutdown)
      check(probe.calls[kShutdown] == 1, "throwing shutdown is not retried");
    else
      check(probe.StoppedAt(step), "exception stops calls and pairs MF");
  }
  Probe missing;
  auto operations = missing.Operations();
  operations.create_texture = {};
  check(!VideoPlaybackSupported(missing.adapter(), operations),
        "missing operation fails closed");
  check(missing.calls[kShutdown] == 1 && missing.calls[kResource] == 0 &&
            missing.calls[kHandle] == 0, "missing operation still shuts down MF");
  Probe missing_shutdown;
  operations = missing_shutdown.Operations();
  operations.shutdown = {};
  check(!VideoPlaybackSupported(missing_shutdown.adapter(), operations),
        "missing shutdown fails closed");
  check(missing_shutdown.calls[kStartup] == 0, "no startup without shutdown");

  std::printf("SUMMARY|%d checks|%d failures\n", checks, failures);
  return failures ? 1 : 0;
}
