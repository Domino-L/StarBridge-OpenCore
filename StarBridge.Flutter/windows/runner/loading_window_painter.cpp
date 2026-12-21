#include "loading_window_painter.h"
#include "native_holiday_preferences.h"

#include <d2d1helper.h>

#include <algorithm>
#include <cmath>
#include <cwchar>
#include <vector>

namespace loading_ui {
namespace {
using D2D1::ColorF;
using D2D1::Point2F;
using D2D1::RectF;
const auto kBackground = ColorF(0x080c10);
const auto kPrimary = ColorF(0xe7eef2);
const auto kMuted = ColorF(0x93a4ae);
const auto kCyan = ColorF(0x87dcf4);
const auto kError = ColorF(0xe8a15a);
constexpr wchar_t kHanFamily[] = L"Source Han Sans CN VF";

// ScmLockupGeometry in lib/design_system/brand/brand_lockup_spec.dart.
constexpr float kBody = 17, kScmWidth = 937, kScmInkHeight = 224;
constexpr float kScmInkTop = 1, kScmCanvasHeight = 226, kScmGap = .45f;
struct Ink { float canvas_height, left, top, height, cap_height; };
constexpr Ink kHans{400, 40, 34, 333, 333};
constexpr Ink kEnglish{200, 40, 21, 159, 129};
// Line width of the hollow place word, before rounding to device pixels.
constexpr float kWordStroke = 1.5f;

}  // namespace

bool Painter::InitializeFactories() {
  return SUCCEEDED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, d2d_.GetAddressOf())) &&
      SUCCEEDED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
          reinterpret_cast<IUnknown**>(write_.GetAddressOf()))) &&
      SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
          IID_PPV_ARGS(wic_.GetAddressOf())));
}

void Painter::LoadFonts() {
  ComPtr<IDWriteFactory5> factory;
  if (FAILED(write_.As(&factory))) return;
  ComPtr<IDWriteFontSetBuilder1> builder;
  if (FAILED(factory->CreateFontSetBuilder(&builder))) return;
  for (auto name : {L"SourceHanSansCN-VF.ttf", L"Saira-VF.ttf", L"Saira-Italic-VF.ttf"}) {
    ComPtr<IDWriteFontFile> file;
    if (SUCCEEDED(factory->CreateFontFileReference((Assets() / L"fonts" / name).c_str(),
                                                  nullptr, &file))) {
      builder->AddFontFile(file.Get());
    }
  }
  ComPtr<IDWriteFontSet> set;
  if (FAILED(builder->CreateFontSet(&set))) return;
  ComPtr<IDWriteFactory6> factory6;
  ComPtr<IDWriteFontCollection2> typographic;
  if (SUCCEEDED(factory.As(&factory6)) &&
      SUCCEEDED(factory6->CreateFontCollectionFromFontSet(
          set.Get(), DWRITE_FONT_FAMILY_MODEL_TYPOGRAPHIC, &typographic))) {
    typographic.As(&fonts_);
    return;
  }
  ComPtr<IDWriteFontCollection1> collection;
  if (SUCCEEDED(factory->CreateFontCollectionFromFontSet(set.Get(), &collection)))
    collection.As(&fonts_);
}

bool Painter::InitializeWindow(HWND window, UINT dpi, const Scene* scene) {
  if (!InitializeFactories()) return false;
  RECT rect{};
  GetClientRect(window, &rect);
  const auto size = D2D1::SizeU(static_cast<UINT32>(rect.right),
                               static_cast<UINT32>(rect.bottom));
  const float scale = static_cast<float>(dpi);
  scale_ = scale / 96;
  const auto properties = D2D1::RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_DEFAULT,
      D2D1::PixelFormat(), scale, scale);
  return SUCCEEDED(d2d_->CreateHwndRenderTarget(properties,
      D2D1::HwndRenderTargetProperties(window, size), &hwnd_target_)) &&
      Initialize(hwnd_target_.Get(), scene);
}

bool Painter::Initialize(ID2D1RenderTarget* target, const Scene* scene) {
  target_ = target;
  scene_ = scene;
  if (FAILED(target_->CreateSolidColorBrush(kPrimary, &brush_))) return false;
  const D2D1_GRADIENT_STOP stops[] = {
      {0, ColorF(0x080c10, .15f)}, {.35f, ColorF(0x080c10, .05f)},
      {.66f, ColorF(0x080c10, .82f)}, {.84f, kBackground}, {1, kBackground}};
  ComPtr<ID2D1GradientStopCollection> gradient;
  if (FAILED(target_->CreateGradientStopCollection(stops, ARRAYSIZE(stops), &gradient)) ||
      FAILED(target_->CreateLinearGradientBrush(
          D2D1::LinearGradientBrushProperties(Point2F(0, 0), Point2F(0, kHeight)),
          gradient.Get(), &shade_))) return false;

  const auto root = Assets();
  if (scene) poster_ = Load(root / L"home-scenes" /
                            (std::wstring(scene->id) + L"-poster-v1.jpg"));
  const auto brand = root / L"brand";
  mark_.Reset();
  if (const auto* holiday = native_holiday::StartupHoliday())
    mark_ = Load(brand / L"holiday" / holiday->mark_file);
  if (!mark_) mark_ = Load(brand / L"starbridge_mark_dark_surface.png");
  scm_ = Load(brand / L"scm_wordmark.png", true);
  hans_ = Load(brand / L"starbridge_wordmark_zh_hans_text_only_dark_surface.png");
  english_ = Load(brand / L"starbridge_wordmark_en_text_only_dark_surface.png");
  LoadFonts();
  return true;
}

ComPtr<IWICBitmapSource> Painter::Load(const std::filesystem::path& path, bool tint) {
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICFormatConverter> converter;
  ComPtr<IWICBitmap> image;
  if (FAILED(wic_->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ,
          WICDecodeMetadataCacheOnDemand, &decoder)) ||
      FAILED(decoder->GetFrame(0, &frame)) ||
      FAILED(wic_->CreateFormatConverter(&converter)) ||
      FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppPBGRA,
          WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom))) return image;
  if (!tint) {
    wic_->CreateBitmapFromSource(converter.Get(), WICBitmapCacheOnLoad, &image);
    return image;
  }
  UINT width = 0, height = 0;
  if (FAILED(converter->GetSize(&width, &height)) || width != 937 || height != 226)
    return image;
  std::vector<BYTE> pixels(width * height * 4);
  if (FAILED(converter->CopyPixels(nullptr, width * 4,
                                  static_cast<UINT>(pixels.size()), pixels.data()))) return image;
  for (size_t i = 0; i < pixels.size(); i += 4) {
    const unsigned alpha = pixels[i + 3];
    pixels[i] = static_cast<BYTE>((0xa5 * alpha + 127) / 255);
    pixels[i + 1] = static_cast<BYTE>((0x98 * alpha + 127) / 255);
    pixels[i + 2] = static_cast<BYTE>((0x8b * alpha + 127) / 255);
  }
  wic_->CreateBitmapFromMemory(width, height, GUID_WICPixelFormat32bppPBGRA, width * 4,
                               static_cast<UINT>(pixels.size()), pixels.data(), &image);
  return image;
}

// Draws a decoded image into a logical rect: the rect is snapped to whole
// device pixels and the image is scaled to exactly that many pixels with a
// high-quality filter, then placed 1:1. Large brand art shrunk 13x by the
// GPU's linear filter is what looked soft and jagged.
void Painter::Image(IWICBitmapSource* source, D2D1_RECT_F rect) {
  if (!source) return;
  const float left = std::round(rect.left * scale_), top = std::round(rect.top * scale_);
  const auto width = static_cast<UINT>(std::max(1.f, std::round((rect.right - rect.left) * scale_)));
  const auto height = static_cast<UINT>(std::max(1.f, std::round((rect.bottom - rect.top) * scale_)));
  ComPtr<ID2D1Bitmap> bitmap;
  for (const auto& entry : scaled_) {
    if (entry.source == source && entry.width == width && entry.height == height)
      bitmap = entry.bitmap;
  }
  if (!bitmap) {
    ComPtr<IWICBitmapScaler> scaler;
    if (FAILED(wic_->CreateBitmapScaler(&scaler)) ||
        (FAILED(scaler->Initialize(source, width, height,
                                   WICBitmapInterpolationModeHighQualityCubic)) &&
         FAILED(scaler->Initialize(source, width, height, WICBitmapInterpolationModeFant))))
      return;
    const auto props = D2D1::BitmapProperties(
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96 * scale_, 96 * scale_);
    if (FAILED(target_->CreateBitmapFromWicBitmap(scaler.Get(), &props, &bitmap))) return;
    if (scaled_.size() >= 24) scaled_.clear();
    scaled_.push_back({source, width, height, bitmap});
  }
  target_->DrawBitmap(bitmap.Get(),
      RectF(left / scale_, top / scale_, (left + width) / scale_, (top + height) / scale_),
      1, D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR);
}

bool Painter::Resize(UINT width, UINT height, UINT dpi) {
  if (!hwnd_target_ || !width || !height) return false;
  const float scale = static_cast<float>(dpi);
  if (scale / 96 != scale_) scaled_.clear();
  scale_ = scale / 96;
  hwnd_target_->SetDpi(scale, scale);
  return SUCCEEDED(hwnd_target_->Resize(D2D1::SizeU(width, height)));
}

void Painter::Fill(D2D1_RECT_F bounds, D2D1_COLOR_F color) {
  brush_->SetColor(color);
  target_->FillRectangle(bounds, brush_.Get());
}

void Painter::Text(const wchar_t* value, D2D1_RECT_F rect, D2D1_COLOR_F color,
                   float size, int weight, bool right, float spacing) {
  ComPtr<IDWriteTextFormat> format;
  const auto font_weight = static_cast<DWRITE_FONT_WEIGHT>(weight);
  UINT32 index = 0;
  BOOL exists = FALSE;
  if (fonts_) fonts_->FindFamilyName(kHanFamily, &index, &exists);
  HRESULT result = write_->CreateTextFormat(exists ? kHanFamily : L"Microsoft YaHei UI",
      exists ? fonts_.Get() : nullptr, font_weight, DWRITE_FONT_STYLE_NORMAL,
      DWRITE_FONT_STRETCH_NORMAL, size, L"", &format);
  if (FAILED(result)) result = write_->CreateTextFormat(L"Segoe UI", nullptr, font_weight,
      DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, size, L"", &format);
  if (FAILED(result)) return;
  format->SetTextAlignment(right ? DWRITE_TEXT_ALIGNMENT_TRAILING : DWRITE_TEXT_ALIGNMENT_LEADING);
  format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
  format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
  const auto length = static_cast<UINT32>(std::wcslen(value));
  brush_->SetColor(color);
  if (spacing != 0) {
    ComPtr<IDWriteTextLayout> layout;
    ComPtr<IDWriteTextLayout1> letterspaced;
    if (SUCCEEDED(write_->CreateTextLayout(value, length, format.Get(), rect.right - rect.left,
        rect.bottom - rect.top, &layout)) && SUCCEEDED(layout.As(&letterspaced))) {
      letterspaced->SetCharacterSpacing(0, spacing, 0, {0, length});
      target_->DrawTextLayout(Point2F(rect.left, rect.top), layout.Get(), brush_.Get());
      return;
    }
  }
  target_->DrawText(value, length, format.Get(), rect, brush_.Get());
}

// The place word's glyph outlines at its spot, upright. Source Han Sans VF
// builds glyphs from overlapping contours; stroking them as they come shows
// every inner edge (the crossed strokes of 米 in 奥, the three 木 of 森), so
// the normal word is first merged into one outline. The origin sits on whole
// device pixels and the stroke is a whole number of device pixels wide.
ComPtr<ID2D1PathGeometry> Painter::WordOutline(const Place& place, bool english, bool merged,
                                               float* stroke) {
  const UINT length = static_cast<UINT>(std::wcslen(place.name));
  if (!length) return nullptr;
  const wchar_t* family_name = english ? L"Saira" : kHanFamily;
  const auto weight = english ? DWRITE_FONT_WEIGHT_EXTRA_BOLD : DWRITE_FONT_WEIGHT_BLACK;
  // Both words lean: Saira ships a true italic face, Source Han Sans is slanted
  // by DirectWrite as vector outlines.
  const auto style = DWRITE_FONT_STYLE_ITALIC;
  UINT index = 0;
  BOOL exists = FALSE;
  ComPtr<IDWriteFontCollection> collection = fonts_;
  if (collection) {
    collection->FindFamilyName(family_name, &index, &exists);
    if (!exists && english) collection->FindFamilyName(L"Saira Thin", &index, &exists);
  }
  if (!exists) {
    if (FAILED(write_->GetSystemFontCollection(collection.ReleaseAndGetAddressOf()))) return nullptr;
    collection->FindFamilyName(english ? L"Segoe UI" : L"Microsoft YaHei UI", &index, &exists);
  }
  ComPtr<IDWriteFontFamily> family;
  ComPtr<IDWriteFont> font;
  ComPtr<IDWriteFontFace> face;
  if (!exists || FAILED(collection->GetFontFamily(index, &family)) ||
      FAILED(family->GetFirstMatchingFont(weight, DWRITE_FONT_STRETCH_NORMAL, style, &font)) ||
      FAILED(font->CreateFontFace(&face))) return nullptr;

  const float size = english
      ? std::min(58.f, std::round(58.f * 3.1f / (static_cast<float>(length) * .64f))) : 58.f;
  std::vector<UINT32> codepoints(length);
  std::vector<UINT16> glyphs(length);
  for (UINT i = 0; i < length; ++i) codepoints[i] = place.name[i];
  if (FAILED(face->GetGlyphIndices(codepoints.data(), length, glyphs.data()))) return nullptr;
  std::vector<DWRITE_GLYPH_METRICS> metrics(length);
  if (FAILED(face->GetDesignGlyphMetrics(glyphs.data(), length, metrics.data()))) return nullptr;
  DWRITE_FONT_METRICS font_metrics{};
  face->GetMetrics(&font_metrics);
  if (!font_metrics.designUnitsPerEm) return nullptr;
  const float em = size / font_metrics.designUnitsPerEm;
  std::vector<FLOAT> advances(length);
  for (UINT i = 0; i < length; ++i)
    advances[i] = metrics[i].advanceWidth * em + size * (english ? .03f : .04f);
  ComPtr<ID2D1PathGeometry> glyph_outline, placed;
  ComPtr<ID2D1GeometrySink> sink;
  if (FAILED(d2d_->CreatePathGeometry(&glyph_outline)) || FAILED(glyph_outline->Open(&sink)) ||
      FAILED(face->GetGlyphRunOutline(size, glyphs.data(), advances.data(), nullptr,
          length, FALSE, FALSE, sink.Get())) || FAILED(sink->Close()) ||
      FAILED(d2d_->CreatePathGeometry(&placed)) ||
      FAILED(placed->Open(sink.ReleaseAndGetAddressOf()))) return nullptr;
  const auto at = D2D1::Matrix3x2F::Translation(std::round(34.f * scale_) / scale_,
      std::round((92.f + size * .88f) * scale_) / scale_);
  const float tolerance = D2D1_DEFAULT_FLATTENING_TOLERANCE / scale_;
  const HRESULT built = merged
      ? glyph_outline->Outline(&at, tolerance, sink.Get())
      : glyph_outline->Simplify(D2D1_GEOMETRY_SIMPLIFICATION_OPTION_CUBICS_AND_LINES, &at,
                                tolerance, sink.Get());
  if (FAILED(built) || FAILED(sink->Close())) return nullptr;
  if (stroke) *stroke = std::max(1.f, std::round(kWordStroke * scale_)) / scale_;
  return placed;
}

void Painter::PlaceName(const Place& place, bool english, WordPass pass) {
  float stroke = 1;
  const auto outline = WordOutline(place, english, pass != WordPass::raw_stroke, &stroke);
  if (!outline) return;
  if (!stroke_style_) {
    d2d_->CreateStrokeStyle(D2D1::StrokeStyleProperties(D2D1_CAP_STYLE_FLAT,
        D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_FLAT, D2D1_LINE_JOIN_MITER_OR_BEVEL, 2),
        nullptr, 0, &stroke_style_);
  }
  if (pass == WordPass::mask) {
    brush_->SetColor(ColorF(0xffffff));
    target_->FillGeometry(outline.Get(), brush_.Get());
    return;
  }
  if (pass != WordPass::normal) {
    brush_->SetColor(ColorF(0xffffff));
    target_->DrawGeometry(outline.Get(), brush_.Get(), stroke, stroke_style_.Get());
    return;
  }
  brush_->SetColor(ColorF(0xe7eef2, .05f));
  target_->FillGeometry(outline.Get(), brush_.Get());
  brush_->SetColor(ColorF(0xe7eef2, .72f));
  target_->DrawGeometry(outline.Get(), brush_.Get(), stroke, stroke_style_.Get());
}

void Painter::Brand(bool hans, float y) {
  const auto& word = hans ? hans_ : english_;
  if (!word) return;
  const Ink& ink = hans ? kHans : kEnglish;
  const float scale = kBody / ink.cap_height;
  const float group_top = y + (30 - ink.height * scale) / 2;
  float x = 28;
  if (mark_) {
    Image(mark_.Get(), RectF(x, y, x + 30, y + 30));
    x += 39;
  }
  if (scm_) {
    const float scm_scale = kBody / kScmInkHeight;
    const float top = group_top - kScmInkTop * scm_scale;
    const float width = kScmWidth * scm_scale;
    Image(scm_.Get(), RectF(x, top, x + width, top + kScmCanvasHeight * scm_scale));
    x += width + kBody * kScmGap;
  }
  x -= ink.left * scale;
  const float top = group_top - ink.top * scale;
  UINT pixels_wide = 0, pixels_high = 0;
  if (FAILED(word->GetSize(&pixels_wide, &pixels_high))) return;
  Image(word.Get(), RectF(x, top, x + pixels_wide * scale, top + ink.canvas_height * scale));
}

void Painter::Button(const wchar_t* text, D2D1_RECT_F bounds, bool primary, bool hot,
                     bool focused) {
  const auto rounded = D2D1::RoundedRect(bounds, 4, 4);
  if (primary || hot) {
    brush_->SetColor(ColorF(hot ? 0x2a4352 : 0x1f2f3a));
    target_->FillRoundedRectangle(rounded, brush_.Get());
  }
  brush_->SetColor(focused ? kCyan : primary ? ColorF(0x87dcf4, .35f)
                                            : ColorF(0xe7eef2, .16f));
  target_->DrawRoundedRectangle(rounded, brush_.Get(), 1);
  bounds.left += 14;
  Text(text, bounds, primary || hot ? kPrimary : kMuted, 12.5f, 400);
}

void Painter::Line(float x1, float y1, float x2, float y2) {
  target_->DrawLine(Point2F(x1, y1), Point2F(x2, y2), brush_.Get(), 1);
}

bool Painter::Draw(const Progress& state, float progress, int hover, int focus) {
  target_->BeginDraw();
  target_->Clear(kBackground);
  UINT poster_width = 0, poster_height = 0;
  if (poster_ && SUCCEEDED(poster_->GetSize(&poster_width, &poster_height)) &&
      poster_width && poster_height) {
    const float pw = static_cast<float>(poster_width), ph = static_cast<float>(poster_height);
    const float scale = std::max(kWidth / pw, kHeight / ph);
    const float x = (kWidth - scale * pw) * .58f;
    const float y = (kHeight - scale * ph) * .40f;
    Image(poster_.Get(), RectF(x, y, x + scale * pw, y + scale * ph));
    target_->FillRectangle(RectF(0, 0, kWidth, kHeight), shade_.Get());
    const auto& place = scene_->places[static_cast<int>(state.language)];
    const bool english = state.language == Language::en;
    PlaceName(place, english);
    Text(place.caption, RectF(40, 181, 350, 200), ColorF(0xe7eef2, .5f),
         10.5f, 400, false, 10.5f * (english ? .22f : .32f));
  }
  if (hover == kClose) Fill(kCloseRect, ColorF(0xc42b1c));
  if (hover == kMinimize) Fill(kMinimizeRect, ColorF(0xe7eef2, .12f));
  brush_->SetColor(ColorF(0xe7eef2, .62f));
  Line(305, 14.5f, 313, 14.5f);
  brush_->SetColor(hover == kClose ? kPrimary : ColorF(0xe7eef2, .62f));
  Line(339.5f, 10.5f, 346.5f, 17.5f);
  Line(346.5f, 10.5f, 339.5f, 17.5f);

  const auto& copy = loading_ui::Text(state.language);
  const bool failed = FailedPhase(state.phase);
  const bool done = state.phase == Phase::complete || state.phase == Phase::ready;
  const auto phase = state.phase;
  const int step = Step(phase);
  const wchar_t* left = done ? copy.ready :
      phase == Phase::host_unavailable ? copy.host_failed :
      phase == Phase::preferences_unavailable ? copy.settings_failed : copy.steps[step];
  std::wstring right;
  if (done) right = copy.opening;
  else if (!failed) right = std::to_wstring(step + 1) + L" / 4";
  else if (phase == Phase::host_unavailable && state.retry_seconds)
    right = RetryCountdown(state.language, *state.retry_seconds);

  const float shift = failed ? 42.f : 0.f;
  Brand(state.language == Language::hans, 293 - shift);
  const auto line = RectF(28, 345 - shift, 332, 363 - shift);
  Text(left, line, failed ? kError : kPrimary, 12.5f, 500);
  Text(right.c_str(), line, kMuted, 12.5f, 400, true);
  Fill(RectF(28, 372 - shift, 332, 374 - shift), ColorF(0xe7eef2, .1f));
  Fill(RectF(28, 372 - shift, 28 + 304 * progress, 374 - shift), failed ? kError : kCyan);
  if (failed) {
    Button(copy.retry, RetryRect(state.language), true, hover == kRetry, focus == kRetry);
    if (HasDetails(state))
      Button(copy.details, DetailsRect(state.language), false, hover == kDetails, focus == kDetails);
  }
  return SUCCEEDED(target_->EndDraw());
}

#ifndef NDEBUG
bool Painter::Export(const std::filesystem::path& path, const Scene* scene,
                     const Progress& progress, float scale) {
  Painter painter;
  if (!painter.InitializeFactories()) return false;
  painter.scale_ = scale;
  const auto width = static_cast<UINT>(360 * scale), height = static_cast<UINT>(400 * scale);
  ComPtr<IWICBitmap> bitmap;
  ComPtr<ID2D1RenderTarget> target;
  auto properties = D2D1::RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_SOFTWARE,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
      96 * scale, 96 * scale);
  if (FAILED(painter.wic_->CreateBitmap(width, height, GUID_WICPixelFormat32bppPBGRA,
          WICBitmapCacheOnLoad, &bitmap)) ||
      FAILED(painter.d2d_->CreateWicBitmapRenderTarget(bitmap.Get(), properties, &target)) ||
      !painter.Initialize(target.Get(), scene) || !painter.Draw(progress, Fraction(progress.phase)))
    return false;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  return SUCCEEDED(painter.wic_->CreateStream(&stream)) &&
      SUCCEEDED(stream->InitializeFromFilename(path.c_str(), GENERIC_WRITE)) &&
      SUCCEEDED(painter.wic_->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) &&
      SUCCEEDED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) &&
      SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) &&
      SUCCEEDED(frame->Initialize(nullptr)) && SUCCEEDED(frame->SetSize(width, height)) &&
      SUCCEEDED(frame->WriteSource(bitmap.Get(), nullptr)) && SUCCEEDED(frame->Commit()) &&
      SUCCEEDED(encoder->Commit());
}

bool Painter::RenderWordPixels(const Place& place, bool english, WordPass pass, float scale,
                               std::vector<BYTE>* pixels, UINT* width, UINT* height) {
  Painter painter;
  if (!painter.InitializeFactories()) return false;
  painter.scale_ = scale;
  *width = static_cast<UINT>(360 * scale);
  *height = static_cast<UINT>(400 * scale);
  ComPtr<IWICBitmap> bitmap;
  ComPtr<ID2D1RenderTarget> target;
  const auto properties = D2D1::RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_SOFTWARE,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
      96 * scale, 96 * scale);
  if (FAILED(painter.wic_->CreateBitmap(*width, *height, GUID_WICPixelFormat32bppPBGRA,
          WICBitmapCacheOnLoad, &bitmap)) ||
      FAILED(painter.d2d_->CreateWicBitmapRenderTarget(bitmap.Get(), properties, &target)) ||
      !painter.Initialize(target.Get(), nullptr)) return false;
  target->BeginDraw();
  target->Clear(ColorF(0, 0));
  painter.PlaceName(place, english, pass);
  if (FAILED(target->EndDraw())) return false;
  pixels->resize(static_cast<size_t>(*width) * *height * 4);
  return SUCCEEDED(bitmap->CopyPixels(nullptr, *width * 4, static_cast<UINT>(pixels->size()),
                                      pixels->data()));
}
#endif
}  // namespace loading_ui
