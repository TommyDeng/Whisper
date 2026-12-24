/// 先画后调：点了按钮，先让“进行中”画出来，再去调会占住线程的系统接口。
library;

import 'package:flutter/widgets.dart';

/// 等当前状态画完一帧。窗口藏着、不画帧时不等；最多等 [limit]，不会一直卡住。
Future<void> nextFrame({
  Duration limit = const Duration(milliseconds: 100),
}) async {
  final binding = WidgetsBinding.instance;
  if (!binding.framesEnabled) return;
  await binding.endOfFrame.timeout(limit, onTimeout: () {});
}
