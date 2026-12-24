#include "flutter_window.h"

#include <optional>
#include <string>
#include <variant>

#include <windows.h>

#include <mmdeviceapi.h>

#include "utils.h"
#include "window_placement.h"

#include "flutter/generated_plugin_registrant.h"

namespace {

// 系统当前默认的播放（eRender）或录音（eCapture）设备的端点 ID，取不到时为空串。
// 通话用它在 WebRTC 枚举出的设备里找到系统默认的那个；主线程已初始化 COM。
std::string DefaultAudioEndpointId(EDataFlow flow) {
  std::string id;
  IMMDeviceEnumerator* enumerator = nullptr;
  if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
                                reinterpret_cast<void**>(&enumerator))) ||
      enumerator == nullptr) {
    return id;
  }
  IMMDevice* device = nullptr;
  if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(flow, eConsole, &device)) &&
      device != nullptr) {
    LPWSTR wide = nullptr;
    if (SUCCEEDED(device->GetId(&wide)) && wide != nullptr) {
      id = Utf8FromUtf16(wide);
      ::CoTaskMemFree(wide);
    }
    device->Release();
  }
  enumerator->Release();
  return id;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // 退出走 windowManager.destroy()（PostQuitMessage）时窗口还在，OnDestroy 没跑，
  // 控制器要到这里才拆。不能交给成员析构：unique_ptr 析构时指针还没清空，拆 Flutter
  // 子窗口发给顶层窗口的 WM_PARENTNOTIFY 会进 MessageHandler，拿着拆了一半的
  // 控制器调 HandleTopLevelWindowProc，引擎里 view_ 已经是空的，读 0x10 崩溃
  // （flutter_windows.dll+0x1e220，0xc000041d）。赋 nullptr 会先清空再析构。
  desktop_channel_ = nullptr;
  flutter_controller_ = nullptr;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  desktop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "whisper/desktop",
          &flutter::StandardMethodCodec::GetInstance());
  desktop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "flash") {
          HWND hwnd = GetHandle();
          if (hwnd != nullptr) {
            FLASHWINFO info = {};
            info.cbSize = sizeof(info);
            info.hwnd = hwnd;
            info.dwFlags = FLASHW_ALL | FLASHW_TIMERNOFG;
            info.uCount = 8;
            info.dwTimeout = 0;
            ::FlashWindowEx(&info);
          }
          result->Success();
        } else if (call.method_name() == "defaultAudioDevices") {
          flutter::EncodableMap devices;
          devices[flutter::EncodableValue("output")] =
              flutter::EncodableValue(DefaultAudioEndpointId(eRender));
          devices[flutter::EncodableValue("input")] =
              flutter::EncodableValue(DefaultAudioEndpointId(eCapture));
          result->Success(flutter::EncodableValue(devices));
        } else if (call.method_name() == "beforeTrayMenu") {
          // 弹菜单的线程不在前台，Windows 就不会在点别处时收起菜单。主窗口不能拿来
          // 用：它会被顶到最前面。上一个菜单还开着就先收起，没有时 EndMenu 什么都不做。
          ::EndMenu();
          if (!::IsWindow(menu_anchor_)) {
            menu_anchor_ = ::CreateWindowExW(
                WS_EX_TOOLWINDOW, L"STATIC", L"", WS_POPUP, 0, 0, 0, 0,
                nullptr, nullptr, ::GetModuleHandleW(nullptr), nullptr);
          }
          if (menu_anchor_ != nullptr) {
            ::SetForegroundWindow(menu_anchor_);
          }
          result->Success();
        } else if (call.method_name() == "afterTrayMenu") {
          // 微软文档对 TrackPopupMenu 的要求：菜单返回后补一条空消息，
          // 不然下一次弹出的菜单可能一闪就没。
          if (::IsWindow(menu_anchor_)) {
            ::PostMessageW(menu_anchor_, WM_NULL, 0, 0);
          }
          result->Success();
        } else if (call.method_name() == "setTitleBar") {
          const auto* mode = std::get_if<std::string>(call.arguments());
          if (mode != nullptr && *mode == "dark") {
            SetTitleBarMode(TitleBarMode::kDark);
          } else if (mode != nullptr && *mode == "light") {
            SetTitleBarMode(TitleBarMode::kLight);
          } else {
            SetTitleBarMode(TitleBarMode::kSystem);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // 开机自启动（--hidden）：不显示窗口，只留托盘图标；用户从托盘点「显示」。
  bool start_hidden = false;
  for (const std::string& argument : project_.dart_entrypoint_arguments()) {
    if (argument == "--hidden") {
      start_hidden = true;
    }
  }
  flutter_controller_->engine()->SetNextFrameCallback([this, start_hidden]() {
    if (!start_hidden) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  track_placement_ = true;
  return true;
}

void FlutterWindow::OnDestroy() {
  desktop_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // 要放在插件前面：window_manager 会截住 WM_EXITSIZEMOVE，不往下传。
  switch (message) {
    case WM_ENTERSIZEMOVE:
      in_size_move_ = true;
      break;
    case WM_EXITSIZEMOVE:
      in_size_move_ = false;
      if (track_placement_) {
        SaveWindowPlacement(hwnd);
      }
      break;
    case WM_MOVE:
    case WM_SIZE:
      if (track_placement_ && !in_size_move_) {
        SaveWindowPlacement(hwnd);
      }
      break;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
