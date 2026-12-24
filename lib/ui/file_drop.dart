/// 接收从系统文件管理器拖进窗口的文件。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:super_clipboard/super_clipboard.dart' show DataReader;
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

/// `flutter test` 里没有原生拖放插件，跳过拖放区域，只渲染 [child]。
final bool kFileDropSupported = !Platform.environment.containsKey(
  'FLUTTER_TEST',
);

/// 把 [child] 变成拖放目标：拖着文件进入时 [onHover] 给 true，离开或松手后给 false；
/// 松手时全部文件的本地路径一次交给 [onFiles]（不在本地的条目忽略）。
class FileDropTarget extends StatelessWidget {
  const FileDropTarget({
    super.key,
    required this.child,
    required this.onHover,
    required this.onFiles,
    this.enabled,
  });

  final Widget child;
  final ValueChanged<bool> onHover;
  final ValueChanged<List<String>> onFiles;

  /// 为 null 时按 [kFileDropSupported]。
  final bool? enabled;

  @override
  Widget build(BuildContext context) {
    if (!(enabled ?? kFileDropSupported)) return child;
    return DropRegion(
      formats: const [Formats.fileUri],
      hitTestBehavior: HitTestBehavior.opaque,
      onDropOver: (event) =>
          event.session.allowedOperations.contains(DropOperation.copy)
          ? DropOperation.copy
          : DropOperation.none,
      onDropEnter: (_) => onHover(true),
      onDropLeave: (_) => onHover(false),
      onPerformDrop: (event) async {
        // 只有在这个回调返回之前能开始读，所以先全部开始，再一起等。
        final paths = await Future.wait([
          for (final item in event.session.items) _path(item.dataReader),
        ]);
        onFiles([...paths.nonNulls]);
      },
      child: child,
    );
  }

  static Future<String?> _path(DataReader? reader) {
    if (reader == null || !reader.canProvide(Formats.fileUri)) {
      return Future.value();
    }
    return readFilePath(reader);
  }
}

/// 从拖放或剪贴板的一项里读出本地文件路径；不是本地文件或读不到时为 null。
Future<String?> readFilePath(DataReader reader) {
  final done = Completer<String?>();
  void finish(String? path) {
    if (!done.isCompleted) done.complete(path);
  }

  final progress = reader.getValue<Uri>(Formats.fileUri, (uri) {
    String? path;
    try {
      if (uri != null && uri.isScheme('file')) path = uri.toFilePath();
    } on UnsupportedError {
      // 不是这台电脑上的路径
    }
    finish(path);
  }, onError: (_) => finish(null));
  if (progress == null) finish(null);
  return done.future;
}
