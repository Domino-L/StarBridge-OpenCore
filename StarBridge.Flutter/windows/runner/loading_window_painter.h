#pragma once

#include "loading_window.h"

#include <d2d1.h>
#include <dwrite_3.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <vector>

namespace loading_ui {
using Microsoft::WRL::ComPtr;
inline constexpr float kWidth = 360, kHeight = 400;
inline constexpr int kMinimize = 1, kClose = 2, kRetry = 3, kDetails = 4;
inline constexpr D2D1_RECT_F kMinimizeRect{292, 0, 326, 28};
inline constexpr D2D1_RECT_F kCloseRect{326, 0, 360, 28};
inline D2D1_RECT_F RetryRect(Language language) {
  return {28, 344, language == Language::en ? 115.f : 106.f, 374};
}
inline D2D1_RECT_F DetailsRect(Language language) {
  const bool english = language == Language::en;
  return {english ? 123.f : 114.f, 344, english ? 191.f : 192.f, 374};
}

inline bool FailedPhase(Phase phase) {
  return phase == Phase::host_unavailable || phase == Phase::preferences_unavailable;
}
inline bool HasDetails(const Progress& progress) {
  return FailedPhase(progress.phase) && progress.details_available &&
         !progress.details.empty();
}
inline int Step(Phase phase) {
  switch (phase) {
    case Phase::connecting:
    case Phase::host_unavailable: return 0;
    case Phase::preferences:
    case Phase::preferences_unavailable: return 1;
    case Phase::account: return 2;
    default: return 3;
  }
}
inline float Fraction(Phase phase) {
  constexpr float steps[]{.18f, .40f, .62f, .86f};
  return phase == Phase::complete || phase == Phase::ready ? 1.f : steps[Step(phase)];
}

class Painter {
 public:
  bool Initialize(ID2D1RenderTarget* target, const Scene* scene);
  bool InitializeWindow(HWND window, UINT dpi, const Scene* scene);
  bool Draw(const Progress& state, float progress, int hover = 0, int focus = 0);
  bool Resize(UINT width, UINT height, UINT dpi);

  // The hollow place word, one merged outline per word. The other passes
  // exist for the overlap test: the filled glyph shape, the stroke alone, and
  // the stroke of the raw (unmerged) glyph outlines it must never look like.
  enum class WordPass { normal, mask, stroke, raw_stroke };
  void PlaceName(const Place& place, bool english, WordPass pass = WordPass::normal);
#ifndef NDEBUG
  // Draws one pass of the word on a transparent 360x400 canvas at [scale]
  // and returns its premultiplied BGRA pixels (overlap test).
  static bool RenderWordPixels(const Place& place, bool english, WordPass pass, float scale,
                               std::vector<BYTE>* pixels, UINT* width, UINT* height);
#endif
#ifndef NDEBUG
  static bool Export(const std::filesystem::path& path, const Scene* scene,
                     const Progress& progress, float scale = 1);
#endif

 private:
  bool InitializeFactories();
  ComPtr<IWICBitmapSource> Load(const std::filesystem::path& path, bool tint = false);
  void Image(IWICBitmapSource* source, D2D1_RECT_F rect);
  void LoadFonts();
  void Fill(D2D1_RECT_F rect, D2D1_COLOR_F color);
  void Text(const wchar_t* value, D2D1_RECT_F rect, D2D1_COLOR_F color,
            float size, int weight, bool right = false, float spacing = 0);
  ComPtr<ID2D1PathGeometry> WordOutline(const Place& place, bool english, bool merged,
                                        float* stroke);
  void Brand(bool hans, float y);
  void Button(const wchar_t* text, D2D1_RECT_F bounds, bool primary, bool hot,
              bool focused);
  void Line(float x1, float y1, float x2, float y2);

  const Scene* scene_ = nullptr;
  ComPtr<ID2D1Factory> d2d_;
  ComPtr<IDWriteFactory> write_;
  ComPtr<IDWriteFontCollection> fonts_;
  ComPtr<IWICImagingFactory> wic_;
  ComPtr<ID2D1RenderTarget> target_;
  ComPtr<ID2D1HwndRenderTarget> hwnd_target_;
  ComPtr<ID2D1SolidColorBrush> brush_;
  ComPtr<ID2D1LinearGradientBrush> shade_;
  ComPtr<ID2D1StrokeStyle> stroke_style_;
  // Decoded at full size; each is drawn through a high-quality scaler at the
  // exact device-pixel size it lands on, never stretched by the GPU.
  ComPtr<IWICBitmapSource> poster_, mark_, scm_, hans_, english_;
  struct Scaled {
    IWICBitmapSource* source;
    UINT width, height;
    ComPtr<ID2D1Bitmap> bitmap;
  };
  std::vector<Scaled> scaled_;
  float scale_ = 1;  // device pixels per logical pixel
};
}  // namespace loading_ui
