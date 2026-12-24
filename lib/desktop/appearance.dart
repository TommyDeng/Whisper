/// 应用的外观：跟随系统、浅色或深色。管选择的存取，并让标题栏跟着应用走。
///
/// 存在应用数据目录的一个小文件里，不放数据库：第一帧就要用，那时数据库还没打开。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;
import 'package:window_manager/window_manager.dart';

import 'window_attention.dart' show kDesktopChannel;

class Appearance extends ValueNotifier<ThemeMode> {
  Appearance({required this._file, required this._titleBar}) : super(fallback);

  /// 没选过，或者读不到时用的。
  static const fallback = ThemeMode.dark;

  final Future<File> Function() _file;
  final Future<void> Function(ThemeMode mode) _titleBar;
  Future<void> _saving = Future.value();

  /// 读上次的选择，把标题栏也设好。要在第一帧之前调用；没选过、读不到或内容不对就用 [fallback]。
  Future<void> load() async {
    try {
      final name = (await (await _file()).readAsString()).trim();
      value = ThemeMode.values.asNameMap()[name] ?? fallback;
    } catch (_) {}
    // 跟随系统时不碰标题栏，它本来就看系统
    if (value != ThemeMode.system) await _applyTitleBar(value);
  }

  /// 换成 [mode]，界面马上变。返回有没有存下来。
  Future<bool> choose(ThemeMode mode) {
    value = mode;
    unawaited(_applyTitleBar(mode));
    // 连着换几次时按顺序写，最后一次的留下
    final saved = _saving.then((_) async {
      try {
        await (await _file()).writeAsString(mode.name, flush: true);
        return true;
      } catch (_) {
        return false;
      }
    });
    _saving = saved;
    return saved;
  }

  /// 标题栏设不成不影响界面。
  Future<void> _applyTitleBar(ThemeMode mode) async {
    try {
      await _titleBar(mode);
    } catch (_) {}
  }
}

/// Windows：由原生层设置，见 windows/runner/win32_window.cpp。
/// `windowManager.setBrightness` 不能用：系统是浅色时，它不会把标题栏变深。
Future<void> setWindowsTitleBar(ThemeMode mode) =>
    kDesktopChannel.invokeMethod<void>('setTitleBar', mode.name);

/// Linux：GTK 没有“改回跟随系统”，所以改回去以后，系统变了由这里再设一次。
class LinuxTitleBar with WidgetsBindingObserver {
  LinuxTitleBar({this.setBrightness = _setBrightness});

  final Future<void> Function(Brightness brightness) setBrightness;
  ThemeMode? _mode;

  static Future<void> _setBrightness(Brightness brightness) =>
      windowManager.setBrightness(brightness);

  Future<void> apply(ThemeMode mode) {
    if (_mode == null) WidgetsBinding.instance.addObserver(this);
    _mode = mode;
    return setBrightness(switch (mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness,
    });
  }

  @override
  void didChangePlatformBrightness() {
    if (_mode != ThemeMode.system) return;
    unawaited(apply(ThemeMode.system).catchError((Object _) {}));
  }
}
