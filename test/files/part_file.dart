import 'dart:io';

import 'package:path/path.dart' as p;

/// [target] 留下的临时文件（名字里带内容哈希）；没有时返回一个不存在的路径。
File partOf(File target) {
  if (target.parent.existsSync()) {
    for (final entry in target.parent.listSync()) {
      final name = p.basename(entry.path);
      if (entry is File &&
          name.startsWith('${p.basename(target.path)}.') &&
          name.endsWith('.part')) {
        return entry;
      }
    }
  }
  return File('${target.path}.part');
}
