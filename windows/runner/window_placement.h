#ifndef RUNNER_WINDOW_PLACEMENT_H_
#define RUNNER_WINDOW_PLACEMENT_H_

#include <windows.h>

// 主窗口放在哪、多大（屏幕坐标，物理像素），是否最大化。
// 最大化时 |bounds| 是还原之后的位置。
struct WindowPlacement {
  RECT bounds;
  bool maximized;
};

// 上次记下的位置。没记过、或者原来的显示器不在了，就在主显示器居中。
// 大小保证放得进显示器，而且不小于 480×560（按显示器缩放换算）。
// 在创建窗口之前调用：窗口一出现就在该在的地方，不会跳一下。
WindowPlacement LoadWindowPlacement();

// 记下 |window| 现在的位置。最小化和全屏时什么都不做，保留之前记的。
void SaveWindowPlacement(HWND window);

#endif  // RUNNER_WINDOW_PLACEMENT_H_
