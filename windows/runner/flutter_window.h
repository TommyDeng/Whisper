#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // 窗口建好之后才开始记位置，建的过程中的移动不算。
  bool track_placement_ = false;

  // 正在用鼠标拖动或缩放：松手时记一次就够了。
  bool in_size_move_ = false;

  // 弹托盘菜单前设为前台的小窗口，不显示、不进任务栏。用到时才建。
  HWND menu_anchor_ = nullptr;

  // 和 Dart 通信的通道（whisper/desktop）：任务栏闪烁、托盘菜单、标题栏、声卡。
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      desktop_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
