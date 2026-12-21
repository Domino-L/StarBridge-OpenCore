#pragma once

#include "loading_window_record.h"

namespace loading_ui {
using loading_record::Language;

struct Copy {
  const wchar_t* title;
  const wchar_t* steps[4];
  const wchar_t* host_failed;
  const wchar_t* settings_failed;
  const wchar_t* retry;
  const wchar_t* details;
  const wchar_t* ready;
  const wchar_t* opening;
  const wchar_t* okay;
  const wchar_t* copy;
  const wchar_t* folder;
  const wchar_t* copied;
};

inline constexpr Copy kCopy[] = {
    {L"SCM 星海舰桥",
     {L"正在启动本机服务", L"正在读取设置", L"正在确认账号", L"正在准备首页"},
     L"本机服务没有启动", L"设置没有读到", L"立即重试", L"查看原因",
     L"准备好了", L"正在进入", L"知道了", L"复制诊断信息", L"打开日志文件夹", L"已复制"},
    {L"SCM 星海艦橋",
     {L"正在啟動本機服務", L"正在讀取設定", L"正在確認帳號", L"正在準備首頁"},
     L"本機服務沒有啟動", L"設定沒有讀到", L"立即重試", L"查看原因",
     L"準備好了", L"正在進入", L"知道了", L"複製診斷資訊", L"打開日誌資料夾", L"已複製"},
    {L"SCM StarBridge",
     {L"Starting local service", L"Reading settings", L"Confirming account", L"Preparing home"},
     L"Local service didn't start", L"Couldn't read settings", L"Retry now", L"Details",
     L"Ready", L"Opening", L"OK", L"Copy diagnostics", L"Open log folder", L"Copied"},
};

inline const Copy& Text(Language language) { return kCopy[static_cast<int>(language)]; }

inline std::wstring RetryCountdown(Language language, int seconds) {
  const auto count = std::to_wstring(seconds);
  switch (language) {
    case Language::hans: return count + L" 秒后自动重试";
    case Language::hant: return count + L" 秒後自動重試";
    case Language::en: return L"Retrying in " + count + L" s";
  }
  return {};
}

struct Place { const wchar_t* name; const wchar_t* caption; };
struct Scene { const wchar_t* id; Place places[3]; };

inline constexpr Scene kScenes[] = {
    {L"orison-night", {{L"奥里森", L"斯坦顿星系　十字军"},
                       {L"奧里森", L"斯坦頓星系　十字軍"},
                       {L"ORISON", L"STANTON SYSTEM　CRUSADER"}}},
    {L"area18-dusk", {{L"18区", L"斯坦顿星系　弧光星"},
                      {L"18區", L"斯坦頓星系　弧光星"},
                      {L"AREA18", L"STANTON SYSTEM　ARCCORP"}}},
    {L"lorville-skyline", {{L"罗威尔", L"斯坦顿星系　赫斯顿"},
                            {L"羅威爾", L"斯坦頓星系　赫斯頓"},
                            {L"LORVILLE", L"STANTON SYSTEM　HURSTON"}}},
    {L"lorville-port", {{L"罗威尔", L"斯坦顿星系　赫斯顿"},
                         {L"羅威爾", L"斯坦頓星系　赫斯頓"},
                         {L"LORVILLE", L"STANTON SYSTEM　HURSTON"}}},
    {L"new-babbage-peaks", {{L"新巴贝奇", L"斯坦顿星系　微科"},
                             {L"新巴貝奇", L"斯坦頓星系　微科"},
                             {L"NEW BABBAGE", L"STANTON SYSTEM　MICROTECH"}}},
};
}  // namespace loading_ui
