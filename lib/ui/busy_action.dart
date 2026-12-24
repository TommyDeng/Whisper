/// “进行中”：给会等待的按钮用。
///
/// 三件事都在这里做，各个页面不用自己写：
/// - 没结束时再点无效；
/// - 超过 [kBusyDelay] 还没结束就显示进行中（要调系统接口的，点下去立刻显示）；
/// - 真正动手之前先让一帧画出来：系统调用可能让整个界面停住，停住之前得先看到反应。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// 过了这么久还没结束，就显示进行中。
const Duration kBusyDelay = Duration(milliseconds: 150);

/// 显示出来以后至少留这么久，不闪一下就没。只影响显示，不挡下一次点击。
const Duration kBusyMinVisible = Duration(milliseconds: 250);

/// 一个操作的进行状态。[running] 为 true 时再调 [run] 无效。
///
/// 按钮自己管自己的用 [BusyAction]；同一个操作有好几个入口（按钮、右键菜单、快捷键）
/// 时，让它们共用一个 [BusyController]。
class BusyController extends ChangeNotifier {
  bool _running = false;
  bool _showing = false;
  bool _disposed = false;
  Object? _tag;
  Timer? _showTimer;
  Timer? _hideTimer;

  /// 操作还没结束。
  bool get running => _running;

  /// 该不该画“进行中”。
  bool get showing => _showing;

  /// 正在做的是哪个操作，见 [run]。
  Object? get tag => _tag;

  /// 正在画的是 [tag] 这个操作的“进行中”。
  bool showingFor(Object tag) => _showing && _tag == tag;

  /// 执行 [action]。上一次还没结束时什么都不做，返回 false。
  ///
  /// [system] 表示要弹系统窗口、动剪贴板之类：立刻显示进行中，不等 [kBusyDelay]。
  /// [tag] 用来区分共用一个控制器的几个操作。[action] 抛的错原样抛出，之后可以再点。
  Future<bool> run(
    Future<void> Function() action, {
    bool system = false,
    Object? tag,
  }) async {
    if (_running || _disposed) return false;
    _running = true;
    _tag = tag;
    _hideTimer?.cancel();
    _showTimer?.cancel();
    _showing = system;
    if (!system) {
      _showTimer = Timer(kBusyDelay, () {
        _showing = true;
        _notify();
      });
    }
    _notify();
    final shown = Stopwatch();
    if (system) shown.start();
    try {
      await _nextFrame();
      await action();
      return true;
    } finally {
      _running = false;
      _showTimer?.cancel();
      if (!_disposed) {
        if (system && shown.elapsed < kBusyMinVisible) {
          _hideTimer = Timer(kBusyMinVisible - shown.elapsed, _hide);
        } else {
          _hide();
        }
      }
    }
  }

  void _hide() {
    _showing = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 等下一帧画完。窗口藏起来时不会有下一帧，所以最多等一小会儿。
  static Future<void> _nextFrame() async {
    final waited = Completer<void>();
    void done() {
      if (!waited.isCompleted) waited.complete();
    }

    final timer = Timer(const Duration(milliseconds: 100), done);
    unawaited(WidgetsBinding.instance.endOfFrame.then((_) => done()));
    await waited.future;
    timer.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    _showTimer?.cancel();
    _hideTimer?.cancel();
    super.dispose();
  }
}

/// 一组按名字取用的 [BusyController]，适合一页里数量不定的条目。
class BusyGroup {
  final _controllers = <Object, BusyController>{};

  /// [key] 对应的控制器，没有就新建。
  BusyController of(Object key) =>
      _controllers.putIfAbsent(key, BusyController.new);

  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _controllers.clear();
  }
}

/// 给一个按钮加上“进行中”。
///
/// ```dart
/// BusyAction(
///   onRun: _save,
///   builder: (context, onPressed, busy) => FilledButton(
///     onPressed: onPressed,
///     child: BusyLabel('保存', busy: busy),
///   ),
/// )
/// ```
class BusyAction extends StatefulWidget {
  const BusyAction({
    super.key,
    required this.onRun,
    required this.builder,
    this.controller,
    this.system = false,
  });

  /// 点了做什么；为 null 时按钮不可点。
  final Future<void> Function()? onRun;

  /// 画按钮。`onPressed` 可以放心连着点；`busy` 为 true 时画成进行中。
  final Widget Function(
    BuildContext context,
    VoidCallback? onPressed,
    bool busy,
  )
  builder;

  /// 和别的入口共用时给；不给就自己建一个。
  final BusyController? controller;

  /// 见 [BusyController.run]。
  final bool system;

  @override
  State<BusyAction> createState() => _BusyActionState();
}

class _BusyActionState extends State<BusyAction> {
  BusyController? _own;

  BusyController get _busy => widget.controller ?? (_own ??= BusyController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.onRun;
    final busy = _busy;
    return ListenableBuilder(
      listenable: busy,
      builder: (context, _) => widget.builder(
        context,
        run == null
            ? null
            : () => unawaited(busy.run(run, system: widget.system)),
        busy.showing,
      ),
    );
  }
}

/// 小转圈。
class BusySpinner extends StatelessWidget {
  const BusySpinner({super.key, this.size = 16, this.color});

  final double size;

  /// 不给就用所在位置的文字颜色。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '进行中',
      child: SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: color ?? DefaultTextStyle.of(context).style.color,
        ),
      ),
    );
  }
}

/// 按钮上的字；进行中时原地换成转圈，按钮不变宽。
class BusyLabel extends StatelessWidget {
  const BusyLabel(this.label, {super.key, required this.busy});

  final String label;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(opacity: busy ? 0 : 1, child: Text(label)),
        if (busy) const BusySpinner(size: 14),
      ],
    );
  }
}

/// 图标按钮；进行中时图标原地换成转圈。
class BusyIconButton extends StatelessWidget {
  const BusyIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onRun,
    this.controller,
    this.system = false,
    this.busyTag,
    this.size = 36,
    this.iconSize = 20,
    this.color = AppTheme.text2,
  });

  final IconData icon;
  final String tooltip;
  final Future<void> Function()? onRun;
  final BusyController? controller;
  final bool system;

  /// 几个按钮共用一个 [controller] 时，只有做这个操作时才转圈。
  final Object? busyTag;
  final double size;
  final double iconSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final tag = busyTag;
    final shared = controller;
    if (tag != null && shared != null) {
      final run = onRun;
      return ListenableBuilder(
        listenable: shared,
        builder: (context, _) => _button(
          run == null
              ? null
              : () => unawaited(shared.run(run, system: system, tag: tag)),
          shared.showingFor(tag),
        ),
      );
    }
    return BusyAction(
      onRun: onRun,
      controller: controller,
      system: system,
      builder: (context, onPressed, busy) => _button(onPressed, busy),
    );
  }

  Widget _button(VoidCallback? onPressed, bool busy) {
    return Stack(
      alignment: Alignment.center,
      children: [
        TermIconButton(
          tooltip: tooltip,
          icon: icon,
          size: size,
          iconSize: iconSize,
          color: busy ? Colors.transparent : color,
          hoverColor: busy ? Colors.transparent : null,
          onPressed: onPressed,
        ),
        if (busy)
          IgnorePointer(child: BusySpinner(size: iconSize - 4, color: color)),
      ],
    );
  }
}
