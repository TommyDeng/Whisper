#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "unelevate.h"
#include "utils.h"
#include "window_placement.h"

namespace {
constexpr const wchar_t kSingleInstanceMutex[] =
    L"Local\\org.tommydeng.whisper.single";

// 已经有一个进程在跑：把那扇窗口请到前台，然后自己退出。
bool FocusExistingInstance() {
  HWND hwnd = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"\u8033\u8bed");
  if (hwnd == nullptr) {
    return false;
  }
  // 只有最小化的才还原：关到托盘的窗口可能是最大化的，SW_RESTORE 会把它缩回去。
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }
  ::ShowWindow(hwnd, SW_SHOW);
  ::SetForegroundWindow(hwnd);
  return true;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (RelaunchUnelevated(command_line, kSingleInstanceMutex)) {
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  const DWORD mutex_error = ::GetLastError();
  // ERROR_ACCESS_DENIED：锁是带管理员权限的实例建的。两个实例不能同时读写一份数据。
  if (mutex_error == ERROR_ALREADY_EXISTS ||
      (mutex == nullptr && mutex_error == ERROR_ACCESS_DENIED)) {
    FocusExistingInstance();
    if (mutex != nullptr) {
      ::CloseHandle(mutex);
    }
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // 界面和窗口消息分在两个线程，一边忙另一边不停。理由见 docs/decisions.md。
  project.set_ui_thread_policy(flutter::UIThreadPolicy::RunOnSeparateThread);

  FlutterWindow window(project);
  const WindowPlacement placement = LoadWindowPlacement();
  if (!window.Create(L"\u8033\u8bed", placement.bounds, placement.maximized)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
