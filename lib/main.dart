import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'app_services.dart';
import 'desktop/autostart.dart';
import 'ui/main_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppServices.instance.errorLog.install();
  // sqflite_common_ffi 在桌面端（Linux/Windows）需要先初始化
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  // 关到托盘和托盘菜单；失败不应让应用起不来。
  await AppServices.instance.window.init().catchError((Object _) {});
  // 窗口画完第一帧才显示，这里先读好外观、设好标题栏，就不会先闪另一套。
  await AppServices.instance.appearance.load();
  runApp(WhisperApp(appearance: AppServices.instance.appearance));
  // 旧版本写下的开机启动项没有 --hidden，这里顺手更新。
  final autostart = Autostart.forPlatform();
  if (autostart != null) {
    unawaited(refreshAutostart(autostart).catchError((Object _) {}));
  }
  AppServices.instance.updates.start();
  // 连接中继放在界面起来之后；失败（例如密钥存储不可用）不应让应用起不来，
  // start 会自己重试，各连接也会自己重连。
  unawaited(AppServices.instance.start().catchError((Object _) {}));
}
