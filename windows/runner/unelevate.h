#ifndef RUNNER_UNELEVATE_H_
#define RUNNER_UNELEVATE_H_

// 名为 |mutex_name| 的互斥锁已经存在，也就是已经有一个实例在跑。
bool IsInstanceRunning(const wchar_t* mutex_name);

// 自己带着管理员权限、而当前用户平时是普通权限时，请资源管理器用普通权限重新
// 打开自己，参数 |command_line| 照带。返回 true 表示新的进程已经起来，自己该退出。
//
// 带着管理员权限时，资源管理器里的文件拖不进来，从普通权限的程序里也粘贴不了。
//
// 任何一步没成都返回 false，照常运行。重新打开时带上 --unelevated，有这个参数就
// 不再试，不会反复重启。要在占用单实例锁、读取任何数据之前调用。
bool RelaunchUnelevated(const wchar_t* command_line, const wchar_t* mutex_name);

#endif  // RUNNER_UNELEVATE_H_
