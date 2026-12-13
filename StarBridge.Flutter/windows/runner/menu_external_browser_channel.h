#ifndef RUNNER_MENU_EXTERNAL_BROWSER_CHANNEL_H_
#define RUNNER_MENU_EXTERNAL_BROWSER_CHANNEL_H_

// Menu surface `localTool` actions for the default-browser small window. The
// bridge has already checked the opening/wanted grant; this only parses the
// exact action shapes. Dart never receives a path, title or page content.

#include <flutter/encodable_value.h>
#include <flutter/method_result.h>
#include <memory>
#include <string>
#include "menu_external_browser.h"

namespace menu_external_browser_channel {

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

inline bool Handles(const std::string& action) {
  return action == "externalBrowserDetect" || action == "externalBrowserOpen" ||
      action == "externalBrowserState" || action == "externalBrowserClose";
}

inline const Value* Field(const Map& map, const char* name) {
  const auto item = map.find(Value(name));
  return item == map.end() ? nullptr : &item->second;
}

inline bool ReadInt(const Map& map, const char* name, LONG& output) {
  const auto* value = Field(map, name);
  if (!value) return false;
  int64_t number = 0;
  if (const auto* wide = std::get_if<int64_t>(value)) number = *wide;
  else if (const auto* narrow = std::get_if<int32_t>(value)) number = *narrow;
  else return false;
  if (number < -32768 || number > 49152) return false;
  output = static_cast<LONG>(number);
  return true;
}

inline std::optional<RECT> ReadBounds(const Value& raw) {
  const auto* map = std::get_if<Map>(&raw);
  LONG x = 0, y = 0, width = 0, height = 0;
  if (!map || map->size() != 4 || !ReadInt(*map, "x", x) || !ReadInt(*map, "y", y) ||
      !ReadInt(*map, "width", width) || !ReadInt(*map, "height", height)) return std::nullopt;
  const RECT rect{x, y, x + width, y + height};
  if (!MenuExternalBrowser::ValidBounds(rect)) return std::nullopt;
  return rect;
}

inline std::wstring Wide(const std::string& text) {
  if (text.empty()) return L"";
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
      static_cast<int>(text.size()), nullptr, 0);
  if (length <= 0) return L"";
  std::wstring wide(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()),
      wide.data(), length);
  return wide;
}

inline Value StateValue(const MenuExternalBrowser::Snapshot& state) {
  Map value{
    {Value("phase"), Value(MenuExternalBrowser::PhaseName(state.phase))},
    {Value("browser"), Value(state.browser)},
    {Value("window"), Value(static_cast<int64_t>(reinterpret_cast<intptr_t>(state.window)))},
    {Value("bounds"), Value()}};
  if (state.bounds) {
    const auto& b = *state.bounds;
    value[Value("bounds")] = Value(Map{
      {Value("x"), Value(static_cast<int64_t>(b.left))}, {Value("y"), Value(static_cast<int64_t>(b.top))},
      {Value("width"), Value(static_cast<int64_t>(b.right - b.left))},
      {Value("height"), Value(static_cast<int64_t>(b.bottom - b.top))}});
  }
  return Value(std::move(value));
}

// `args` holds exactly {opening, action} plus the action's own fields.
inline void Handle(MenuExternalBrowser& browser, const std::string& action, const Map& args,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  const auto invalid = [&result]() { result->Error("menuExternalBrowser.invalid", "Invalid external browser request"); };
  if (action == "externalBrowserOpen") {
    const auto* url_raw = Field(args, "url");
    const auto* url = url_raw ? std::get_if<std::string>(url_raw) : nullptr;
    const auto* bounds_raw = Field(args, "bounds");
    const size_t expected = bounds_raw ? 4u : 3u;
    if (!url || url->size() > 4096 || args.size() != expected) { invalid(); return; }
    std::optional<RECT> bounds;
    if (bounds_raw && !bounds_raw->IsNull()) {
      bounds = ReadBounds(*bounds_raw);
      if (!bounds) { invalid(); return; }
    }
    const auto wide = Wide(*url);
    if (wide.empty()) { result->Error("menuExternalBrowser.invalid_url", "Invalid address"); return; }
    if (const char* error = browser.Open(wide, bounds)) {
      result->Error(error, "External browser unavailable", StateValue(browser.State()));
      return;
    }
    result->Success(StateValue(browser.State()));
    return;
  }
  if (args.size() != 2) { invalid(); return; }
  if (action == "externalBrowserDetect") {
    const auto detection = browser.Detect();
    result->Success(Value(Map{{Value("supported"), Value(detection.supported)},
                              {Value("browser"), Value(detection.browser)}}));
  } else if (action == "externalBrowserState") {
    result->Success(StateValue(browser.State()));
  } else {
    browser.Close();
    result->Success(StateValue(browser.State()));
  }
}

}  // namespace menu_external_browser_channel

#endif
