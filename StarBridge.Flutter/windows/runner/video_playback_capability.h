// Fail closed for WARP/basic renderers, missing outputs, D3D11 device failure,
// MF manager failure, and texture/shared-handle failure. Probe the same adapter
// as video_player_win 3.2.2, without waiting for VBlank or starting playback:
// - GetDesc1: reject SOFTWARE and Microsoft Basic Render Driver;
// - my_grabber_player.cpp:285-290: EnumOutputs + GetDesc, no WaitForVBlank;
// - my_grabber_player.cpp:37-72: device, multithread, MF manager/reset, latency;
// - my_grabber_player.cpp:77-95: shared BGRA render-target texture (64x64 probe);
// - video_player_win_plugin.cpp:198-202: IDXGIResource1 and GetSharedHandle.
// Basic Display Adapter is not necessarily WARP: it must pass the full probe.
#ifndef RUNNER_VIDEO_PLAYBACK_CAPABILITY_H_
#define RUNNER_VIDEO_PLAYBACK_CAPABILITY_H_

#include <d3d10_1.h>  // ID3D10Multithread; d3d10_1 must precede d3d10
#include <d3d11.h>
#include <dxgi1_2.h>
#include <mfapi.h>
#include <mfobjects.h>
#include <wrl/client.h>
#include <functional>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "mfplat.lib")

// Object-producing operations report pointer presence separately from HRESULT.
// Production owns the actual COM objects in one local ComPtr context; tests
// inject success-with-null without fabricating unsafe COM objects.
struct VideoPlaybackOperations {
  using ObjectOperation = std::function<HRESULT(bool*)>;
  std::function<HRESULT(IDXGIAdapter*, DXGI_ADAPTER_DESC1*, bool*)> describe;
  std::function<HRESULT(IDXGIAdapter*, bool*)> first_output;
  std::function<HRESULT()> describe_output;
  std::function<HRESULT(IDXGIAdapter*, bool*)> create_device;
  ObjectOperation query_multithread;
  std::function<void()> protect_multithread;
  std::function<HRESULT()> startup;
  std::function<HRESULT()> shutdown;
  ObjectOperation create_manager;
  std::function<HRESULT()> reset_device;
  ObjectOperation query_dxgi_device;
  std::function<HRESULT()> set_frame_latency;
  ObjectOperation create_texture;
  ObjectOperation query_resource;
  std::function<HRESULT(HANDLE*)> shared_handle;
};

// Each successful MFStartup owns exactly one MFShutdown, including exceptions.
class VideoPlaybackMfSession {
 public:
  explicit VideoPlaybackMfSession(const VideoPlaybackOperations& operations)
      : operations_(operations) {}
  VideoPlaybackMfSession(const VideoPlaybackMfSession&) = delete;
  VideoPlaybackMfSession& operator=(const VideoPlaybackMfSession&) = delete;
  ~VideoPlaybackMfSession() noexcept {
    if (active_) {
      try { Finish(); } catch (...) {}
    }
  }
  HRESULT Start() {
    if (!operations_.shutdown) return E_INVALIDARG;
    const HRESULT status = operations_.startup();
    active_ = SUCCEEDED(status);
    return status;
  }
  HRESULT Finish() {
    active_ = false;
    return operations_.shutdown();
  }

 private:
  const VideoPlaybackOperations& operations_;
  bool active_ = false;
};

inline bool VideoPlaybackSupported(
    IDXGIAdapter* adapter, const VideoPlaybackOperations& operations) noexcept {
  if (!adapter) return false;
  try {
    DXGI_ADAPTER_DESC1 description{};
    bool present = false;
    if (FAILED(operations.describe(adapter, &description, &present)) || !present)
      return false;
    if ((description.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) != 0 ||
        (description.VendorId == 0x1414 && description.DeviceId == 0x8C))
      return false;
    present = false;
    if (operations.first_output(adapter, &present) != S_OK || !present)
      return false;
    if (FAILED(operations.describe_output())) return false;
    present = false;
    if (FAILED(operations.create_device(adapter, &present)) || !present)
      return false;
    present = false;
    if (FAILED(operations.query_multithread(&present)) || !present) return false;
    // BOOL is the previous protection state, not a success indicator.
    operations.protect_multithread();
    VideoPlaybackMfSession mf(operations);
    if (FAILED(mf.Start())) return false;
    present = false;
    if (FAILED(operations.create_manager(&present)) || !present) return false;
    if (FAILED(operations.reset_device())) return false;
    present = false;
    if (FAILED(operations.query_dxgi_device(&present)) || !present) return false;
    if (FAILED(operations.set_frame_latency())) return false;
    present = false;
    if (FAILED(operations.create_texture(&present)) || !present) return false;
    present = false;
    if (FAILED(operations.query_resource(&present)) || !present) return false;
    HANDLE handle = nullptr;
    if (FAILED(operations.shared_handle(&handle)) || !handle) return false;
    return SUCCEEDED(mf.Finish());
  } catch (...) {
    return false;
  }
}

inline bool VideoPlaybackSupported(IDXGIAdapter* adapter) noexcept {
  if (!adapter) return false;
  try {
    using Microsoft::WRL::ComPtr;
    ComPtr<IDXGIAdapter1> adapter1;
    ComPtr<IDXGIOutput> output;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D10Multithread> multithread;
    ComPtr<IMFDXGIDeviceManager> manager;
    ComPtr<IDXGIDevice2> dxgi_device;
    ComPtr<ID3D11Texture2D> texture;
    ComPtr<IDXGIResource1> resource;
    UINT token = 0;
    return VideoPlaybackSupported(adapter, {
        [&](IDXGIAdapter* value, DXGI_ADAPTER_DESC1* desc, bool* present) {
          const HRESULT status = value->QueryInterface(IID_PPV_ARGS(&adapter1));
          *present = adapter1 != nullptr;
          if (FAILED(status) || !adapter1)
            return FAILED(status) ? status : E_POINTER;
          return adapter1->GetDesc1(desc);
        },
        [&](IDXGIAdapter* value, bool* present) {
          const HRESULT status = value->EnumOutputs(0, &output);
          *present = output != nullptr;
          return status;
        },
        [&]() {
          DXGI_OUTPUT_DESC desc{};
          return output->GetDesc(&desc);
        },
        [&](IDXGIAdapter* value, bool* present) {
          const HRESULT status = D3D11CreateDevice(value,
              D3D_DRIVER_TYPE_UNKNOWN, nullptr,
              D3D11_CREATE_DEVICE_VIDEO_SUPPORT |
                  D3D11_CREATE_DEVICE_BGRA_SUPPORT |
                  D3D11_CREATE_DEVICE_PREVENT_INTERNAL_THREADING_OPTIMIZATIONS,
              nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, nullptr);
          *present = device != nullptr;
          return status;
        },
        [&](bool* present) {
          const HRESULT status = device.As(&multithread);
          *present = multithread != nullptr;
          return status;
        },
        [&]() { multithread->SetMultithreadProtected(TRUE); },
        []() { return MFStartup(MF_VERSION, MFSTARTUP_LITE); },
        [&]() {
          manager.Reset();  // Release MF's device references before shutdown.
          return MFShutdown();
        },
        [&](bool* present) {
          const HRESULT status = MFCreateDXGIDeviceManager(&token, &manager);
          *present = manager != nullptr;
          return status;
        },
        [&]() { return manager->ResetDevice(device.Get(), token); },
        [&](bool* present) {
          const HRESULT status = device.As(&dxgi_device);
          *present = dxgi_device != nullptr;
          return status;
        },
        [&]() { return dxgi_device->SetMaximumFrameLatency(1); },
        [&](bool* present) {
          D3D11_TEXTURE2D_DESC desc{};
          desc.Width = 64;
          desc.Height = 64;
          desc.MipLevels = 1;
          desc.ArraySize = 1;
          desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
          desc.SampleDesc.Count = 1;
          desc.Usage = D3D11_USAGE_DEFAULT;
          desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
          desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
          const HRESULT status = device->CreateTexture2D(&desc, nullptr, &texture);
          *present = texture != nullptr;
          return status;
        },
        [&](bool* present) {
          const HRESULT status = texture.As(&resource);
          *present = resource != nullptr;
          return status;
        },
        [&](HANDLE* handle) { return resource->GetSharedHandle(handle); }});
    // GetSharedHandle returns a DXGI-owned legacy handle: do not CloseHandle.
  } catch (...) {
    return false;
  }
}

#endif  // RUNNER_VIDEO_PLAYBACK_CAPABILITY_H_
