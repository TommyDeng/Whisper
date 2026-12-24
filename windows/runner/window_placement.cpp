#include "window_placement.h"

#include <flutter_windows.h>

#include <algorithm>

namespace {

constexpr const wchar_t kRegistryKey[] = L"Software\\TommyDeng\\Whisper";
constexpr const wchar_t kRegistryValue[] = L"WindowPlacement";

// 以下都是 100% 缩放时的像素。
constexpr LONG kDefaultWidth = 1280;
constexpr LONG kDefaultHeight = 720;
// 和 lib/desktop/window_memory.dart 的 kMinWindowSize 一致。
constexpr LONG kMinWidth = 480;
constexpr LONG kMinHeight = 560;
// 窗口四周看不见的拖动边框，所以贴边的窗口会比工作区略大一点。
constexpr LONG kBorderSlack = 16;
constexpr LONG kTitleBarHeight = 32;
// 标题栏至少要露出这么宽，才算还能用鼠标拖回来。
constexpr LONG kReachableWidth = 64;

// 超出这个范围的坐标当作坏数据。
constexpr LONG kMaxCoordinate = 100000;

// 存在注册表里的内容（REG_BINARY）。
struct StoredPlacement {
  LONG left;
  LONG top;
  LONG width;
  LONG height;
  DWORD dpi;
  DWORD maximized;
};

LONG ScaleBetween(LONG value, UINT to_dpi, UINT from_dpi) {
  return ::MulDiv(value, static_cast<int>(to_dpi), static_cast<int>(from_dpi));
}

LONG Scale(LONG value, UINT dpi) {
  return ScaleBetween(value, dpi, USER_DEFAULT_SCREEN_DPI);
}

bool ReadStored(StoredPlacement* stored) {
  DWORD size = sizeof(*stored);
  const LSTATUS status =
      ::RegGetValueW(HKEY_CURRENT_USER, kRegistryKey, kRegistryValue,
                     RRF_RT_REG_BINARY, nullptr, stored, &size);
  return status == ERROR_SUCCESS && size == sizeof(*stored) &&
         stored->left >= -kMaxCoordinate && stored->left <= kMaxCoordinate &&
         stored->top >= -kMaxCoordinate && stored->top <= kMaxCoordinate &&
         stored->width > 0 && stored->width <= kMaxCoordinate &&
         stored->height > 0 && stored->height <= kMaxCoordinate &&
         stored->dpi >= USER_DEFAULT_SCREEN_DPI && stored->dpi <= 960;
}

MONITORINFO GetInfo(HMONITOR monitor) {
  MONITORINFO info = {};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(monitor, &info)) {
    info.rcMonitor = {0, 0, kDefaultWidth, kDefaultHeight};
    info.rcWork = info.rcMonitor;
  }
  return info;
}

RECT Centered(const RECT& area, LONG width, LONG height) {
  const LONG left = area.left + (area.right - area.left - width) / 2;
  const LONG top = area.top + (area.bottom - area.top - height) / 2;
  return {left, top, left + width, top + height};
}

// |value| 不超过 |available|，也不小于 |minimum|（放不下时以放得下为准）。
LONG FitSide(LONG value, LONG minimum, LONG available) {
  return std::clamp(value, std::min(minimum, available), available);
}

bool TitleBarReachable(const RECT& bounds, const RECT& work, UINT dpi) {
  const LONG height = Scale(kTitleBarHeight, dpi);
  const RECT title_bar = {bounds.left, bounds.top, bounds.right,
                          bounds.top + height};
  RECT visible = {};
  return ::IntersectRect(&visible, &title_bar, &work) &&
         visible.right - visible.left >= Scale(kReachableWidth, dpi) &&
         visible.bottom - visible.top >= height / 2;
}

// 最大化的窗口还原之后的位置（屏幕坐标）。
bool GetRestoredBounds(HWND window, RECT* bounds) {
  WINDOWPLACEMENT placement = {};
  placement.length = sizeof(placement);
  if (!::GetWindowPlacement(window, &placement)) {
    return false;
  }
  const RECT normal = placement.rcNormalPosition;
  const HMONITOR current =
      ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  const HMONITOR previous = ::MonitorFromRect(&normal, MONITOR_DEFAULTTONEAREST);
  const MONITORINFO info = GetInfo(current);
  if (current != previous) {
    // 拖到另一个显示器上最大化的：还原位置还在原来那个显示器。
    // 下次要在现在这个显示器上最大化，所以换算过来。
    const UINT to_dpi = FlutterDesktopGetDpiForMonitor(current);
    const UINT from_dpi = FlutterDesktopGetDpiForMonitor(previous);
    *bounds = Centered(
        info.rcWork,
        ScaleBetween(normal.right - normal.left, to_dpi, from_dpi),
        ScaleBetween(normal.bottom - normal.top, to_dpi, from_dpi));
    return true;
  }
  // rcNormalPosition 从工作区左上角算起（任务栏在上边或左边时和屏幕坐标不同）。
  *bounds = normal;
  ::OffsetRect(bounds, info.rcWork.left - info.rcMonitor.left,
               info.rcWork.top - info.rcMonitor.top);
  return true;
}

}  // namespace

WindowPlacement LoadWindowPlacement() {
  StoredPlacement stored = {};
  const bool found = ReadStored(&stored);

  HMONITOR monitor = nullptr;
  if (found) {
    const RECT previous = {stored.left, stored.top, stored.left + stored.width,
                           stored.top + stored.height};
    monitor = ::MonitorFromRect(&previous, MONITOR_DEFAULTTONULL);
  }
  const bool on_screen = monitor != nullptr;
  if (!on_screen) {
    monitor = ::MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  }
  const RECT work = GetInfo(monitor).rcWork;
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);

  // 缩放比例变过的话跟着换算，看上去还是原来那么大。
  const LONG wanted_width = found ? ScaleBetween(stored.width, dpi, stored.dpi)
                                  : Scale(kDefaultWidth, dpi);
  const LONG wanted_height = found
                                 ? ScaleBetween(stored.height, dpi, stored.dpi)
                                 : Scale(kDefaultHeight, dpi);
  const LONG slack = Scale(kBorderSlack, dpi);
  const LONG width = FitSide(wanted_width, Scale(kMinWidth, dpi),
                             work.right - work.left + slack);
  const LONG height = FitSide(wanted_height, Scale(kMinHeight, dpi),
                              work.bottom - work.top + slack);

  WindowPlacement placement = {};
  placement.maximized = found && stored.maximized != 0;
  placement.bounds = {stored.left, stored.top, stored.left + width,
                      stored.top + height};
  if (!on_screen || !TitleBarReachable(placement.bounds, work, dpi)) {
    placement.bounds = Centered(work, width, height);
  }
  return placement;
}

void SaveWindowPlacement(HWND window) {
  // 没有可拖动的边框，就是正在全屏看图（window_manager 会去掉 WS_THICKFRAME）。
  const LONG style = ::GetWindowLongW(window, GWL_STYLE);
  if (::IsIconic(window) || (style & WS_THICKFRAME) == 0) {
    return;
  }
  const bool maximized = ::IsZoomed(window) != FALSE;
  RECT bounds = {};
  if (maximized) {
    if (!GetRestoredBounds(window, &bounds)) {
      return;
    }
  } else if (!::GetWindowRect(window, &bounds)) {
    return;
  }

  StoredPlacement stored = {};
  stored.left = bounds.left;
  stored.top = bounds.top;
  stored.width = bounds.right - bounds.left;
  stored.height = bounds.bottom - bounds.top;
  stored.dpi = FlutterDesktopGetDpiForMonitor(
      ::MonitorFromRect(&bounds, MONITOR_DEFAULTTONEAREST));
  stored.maximized = maximized ? 1 : 0;
  // 记不下来就算了，下次按默认位置打开。
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kRegistryKey, kRegistryValue, REG_BINARY,
                    &stored, sizeof(stored));
}
