#include "unelevate.h"

// windows.h 要在最前面：它把 ShellExecute 定义成宏，shldisp.h 里的同名方法要跟着变。
#include <windows.h>

#include <exdisp.h>
#include <servprov.h>
#include <shldisp.h>
#include <shlguid.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <cwchar>
#include <string>

bool IsInstanceRunning(const wchar_t* mutex_name) {
  HANDLE mutex = ::OpenMutexW(SYNCHRONIZE, FALSE, mutex_name);
  if (mutex != nullptr) {
    ::CloseHandle(mutex);
    return true;
  }
  // 锁是另一种权限的实例建的，这边打不开，但它确实在。
  return ::GetLastError() == ERROR_ACCESS_DENIED;
}

#ifdef _DEBUG

// 调试时从带管理员权限的终端 flutter run，换了进程就接不上调试器了。
bool RelaunchUnelevated(const wchar_t* command_line,
                        const wchar_t* mutex_name) {
  return false;
}

#else

namespace {

using Microsoft::WRL::ComPtr;

// 只在这里用，Dart 那边不看它。
constexpr const wchar_t kUnelevatedArgument[] = L"--unelevated";

// 新进程起来（占上单实例锁）最多等多久。
constexpr int kLaunchAttempts = 50;
constexpr DWORD kLaunchPollMs = 100;

class ScopedBstr {
 public:
  explicit ScopedBstr(const std::wstring& text)
      : value_(::SysAllocString(text.c_str())) {}
  ~ScopedBstr() { ::SysFreeString(value_); }
  ScopedBstr(const ScopedBstr&) = delete;
  ScopedBstr& operator=(const ScopedBstr&) = delete;

  BSTR get() const { return value_; }

  // 借用这个字符串的 VARIANT，不用另外释放。
  VARIANT variant() const {
    VARIANT result;
    ::VariantInit(&result);
    result.vt = VT_BSTR;
    result.bstrVal = value_;
    return result;
  }

 private:
  BSTR value_;
};

VARIANT IntVariant(LONG value) {
  VARIANT result;
  ::VariantInit(&result);
  result.vt = VT_I4;
  result.lVal = value;
  return result;
}

// 经 UAC 提升过权限：同一个用户另有一份普通权限的令牌。
// 关掉了 UAC、或者用内置管理员账户登录时不是这种，换也换不下来。
bool IsElevatedByUac() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION_TYPE type = TokenElevationTypeDefault;
  DWORD size = 0;
  const BOOL ok = ::GetTokenInformation(token, TokenElevationType, &type,
                                        sizeof(type), &size);
  ::CloseHandle(token);
  return ok != FALSE && type == TokenElevationTypeFull;
}

// 这几个环境变量只对当前进程有效，由资源管理器打开的新进程拿不到。
bool HasEnvironmentOverrides() {
  for (const wchar_t* name :
       {L"WHISPER_PROFILE", L"WHISPER_RELAY_URL", L"WHISPER_FORCE_RELAY"}) {
    if (::GetEnvironmentVariableW(name, nullptr, 0) != 0) {
      return true;
    }
  }
  return false;
}

std::wstring ExecutablePath() {
  std::wstring path(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, path.data(),
                                            static_cast<DWORD>(path.size()));
  if (length == 0 || length >= path.size()) {
    return std::wstring();
  }
  path.resize(length);
  return path;
}

// 桌面（资源管理器进程里的那个窗口）的自动化对象。由它打开的程序用的是资源管理器
// 的权限，也就是用户平时的权限。这是微软推荐的做法：
// https://devblogs.microsoft.com/oldnewthing/20131118-00/?p=2643
ComPtr<IShellDispatch2> DesktopShell() {
  ComPtr<IShellWindows> windows;
  if (FAILED(::CoCreateInstance(CLSID_ShellWindows, nullptr,
                                CLSCTX_LOCAL_SERVER, IID_PPV_ARGS(&windows)))) {
    return nullptr;
  }
  VARIANT location = IntVariant(CSIDL_DESKTOP);
  VARIANT empty;
  ::VariantInit(&empty);
  long handle = 0;
  ComPtr<IDispatch> desktop;
  // 没找到时返回 S_FALSE，desktop 是空的。
  if (FAILED(windows->FindWindowSW(&location, &empty, SWC_DESKTOP, &handle,
                                   SWFO_NEEDDISPATCH, &desktop)) ||
      desktop == nullptr) {
    return nullptr;
  }
  ComPtr<IServiceProvider> provider;
  ComPtr<IShellBrowser> browser;
  ComPtr<IShellView> view;
  ComPtr<IDispatch> background;
  ComPtr<IShellFolderViewDual> folder_view;
  ComPtr<IDispatch> application;
  ComPtr<IShellDispatch2> shell;
  if (FAILED(desktop.As(&provider)) ||
      FAILED(provider->QueryService(SID_STopLevelBrowser,
                                    IID_PPV_ARGS(&browser))) ||
      FAILED(browser->QueryActiveShellView(&view)) || view == nullptr ||
      FAILED(view->GetItemObject(SVGIO_BACKGROUND,
                                 IID_PPV_ARGS(&background))) ||
      FAILED(background.As(&folder_view)) ||
      FAILED(folder_view->get_Application(&application)) ||
      application == nullptr || FAILED(application.As(&shell))) {
    return nullptr;
  }
  return shell;
}

bool OpenFromExplorer(const std::wstring& path, const std::wstring& arguments) {
  const HRESULT initialized =
      ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (FAILED(initialized)) {
    return false;
  }
  bool opened = false;
  {
    // COM 对象要在 CoUninitialize 之前放掉，所以单独一层。
    ComPtr<IShellDispatch2> shell = DesktopShell();
    if (shell != nullptr) {
      const ScopedBstr file(path);
      const ScopedBstr parameters(arguments);
      const ScopedBstr directory(path.substr(0, path.find_last_of(L'\\')));
      const ScopedBstr operation(L"open");
      // 让资源管理器打开的窗口能到前台来。
      ::AllowSetForegroundWindow(ASFW_ANY);
      opened = SUCCEEDED(shell->ShellExecute(
          file.get(), parameters.variant(), directory.variant(),
          operation.variant(), IntVariant(SW_SHOWNORMAL)));
    }
  }
  ::CoUninitialize();
  return opened;
}

}  // namespace

bool RelaunchUnelevated(const wchar_t* command_line,
                        const wchar_t* mutex_name) {
  // 已经有实例在跑时也不换：接下来只是把它的窗口请到前台。
  if (std::wcsstr(command_line, kUnelevatedArgument) != nullptr ||
      !IsElevatedByUac() || HasEnvironmentOverrides() ||
      IsInstanceRunning(mutex_name) || ::GetShellWindow() == nullptr) {
    return false;
  }
  const std::wstring path = ExecutablePath();
  if (path.empty()) {
    return false;
  }
  std::wstring arguments(command_line);
  if (!arguments.empty()) {
    arguments += L' ';
  }
  arguments += kUnelevatedArgument;
  if (!OpenFromExplorer(path, arguments)) {
    return false;
  }
  // 资源管理器说打开了不等于真的起来了，等新进程占上单实例锁再走。
  for (int i = 0; i < kLaunchAttempts; ++i) {
    if (IsInstanceRunning(mutex_name)) {
      return true;
    }
    ::Sleep(kLaunchPollMs);
  }
  return false;
}

#endif  // _DEBUG
