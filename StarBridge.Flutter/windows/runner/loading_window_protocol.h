#pragma once

#include "loading_window.h"

#include <flutter/encodable_value.h>
#include <array>

namespace loading_protocol {
using flutter::EncodableMap;
using flutter::EncodableValue;

inline const EncodableValue* Find(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

inline const char* LanguageName(loading_ui::Language language) {
  constexpr const char* names[]{"zh-Hans", "zh-Hant", "en"};
  return names[static_cast<int>(language)];
}

inline bool NullableText(const EncodableMap& map, const char* key,
                         size_t limit, std::wstring& text) {
  const auto* field = Find(map, key);
  if (!field) return false;
  if (field->IsNull()) return true;
  const auto* value = std::get_if<std::string>(field);
  if (!value || value->size() > 4 * limit || value->find('\0') != std::string::npos)
    return false;
  if (value->empty()) return true;
  const auto bytes = static_cast<int>(value->size());
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      value->data(), bytes, nullptr, 0);
  if (length <= 0 || static_cast<size_t>(length) > limit) return false;
  text.resize(length);
  return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value->data(), bytes,
                            text.data(), length) == length;
}

inline std::optional<loading_ui::Progress> ParseProgress(const EncodableValue* arguments) {
  using Phase = loading_ui::Phase;
  const auto* map = arguments ? std::get_if<EncodableMap>(arguments) : nullptr;
  if (!map || map->size() != 8) return {};
  const auto* phase = Find(*map, "phase");
  const auto* phase_name = phase ? std::get_if<std::string>(phase) : nullptr;
  const auto* language = Find(*map, "language");
  const auto* language_name = language ? std::get_if<std::string>(language) : nullptr;
  const auto lang = language_name ? loading_record::ParseLanguage(*language_name) : std::nullopt;
  const auto* details = Find(*map, "detailsAvailable");
  const auto* available = details ? std::get_if<bool>(details) : nullptr;
  const auto* retry = Find(*map, "retryInSeconds");
  const auto* shell = Find(*map, "shellFrameRequested");
  const auto* shell_requested = shell ? std::get_if<bool>(shell) : nullptr;
  constexpr std::array<std::string_view, 8> names{
      "connecting", "preferences", "account", "content", "ready",
      "hostUnavailable", "preferencesUnavailable", "complete"};
  if (!phase_name || !lang || !available || !retry || !shell_requested) return {};
  const auto found = std::find(names.begin(), names.end(), *phase_name);
  if (found == names.end()) return {};
  loading_ui::Progress progress{};
  progress.phase = static_cast<Phase>(found - names.begin());
  progress.language = *lang;
  progress.details_available = *available;
  progress.shell_frame_requested = *shell_requested;
  if (!retry->IsNull()) {
    const auto* short_value = std::get_if<int32_t>(retry);
    const auto* long_value = std::get_if<int64_t>(retry);
    if (!short_value && !long_value) return {};
    const auto value = short_value ? *short_value : *long_value;
    if (value < 0 || value > INT_MAX) return {};
    progress.retry_seconds = static_cast<int>(value);
  }
  if (!NullableText(*map, "detailsText", 4096, progress.details) ||
      !NullableText(*map, "diagnosticsText", 8192, progress.diagnostics) ||
      !NullableText(*map, "logFolder", 32767, progress.log_folder)) return {};
  return progress;
}

inline std::optional<std::string> ParseRecord(const EncodableValue* arguments) {
  const auto* map = arguments ? std::get_if<EncodableMap>(arguments) : nullptr;
  if (!map || map->size() != 2) return {};
  const auto* language = Find(*map, "language");
  const auto* name = language ? std::get_if<std::string>(language) : nullptr;
  const auto* minimized = Find(*map, "startMinimized");
  const auto* value = minimized ? std::get_if<bool>(minimized) : nullptr;
  if (!name || !loading_record::ParseLanguage(*name) || !value) return {};
  return "schema=1\nlanguage=" + *name + "\nstartMinimized=" + (*value ? "1\n" : "0\n");
}
}  // namespace loading_protocol
