/// 看大图：铺满整个耳语窗口，可以再切到占满整个显示器。
///
/// 要求见 docs/ux-round-2026-12.md 第 3 节“看图”。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../storage/settings_store.dart';
import 'app_theme.dart';
import 'busy_action.dart';
import 'chat_images.dart';

/// 能翻到的一张图。
class ViewerImage {
  const ViewerImage({required this.id, required this.path, required this.name});

  final String id;
  final String path;
  final String name;
}

/// 全屏和“上次是不是全屏”；测试时替换。
class ViewerWindow {
  const ViewerWindow();

  static const _setting = 'imageViewerFullScreen';

  /// 切换失败时返回 false。
  Future<bool> setFullScreen(bool value) async {
    try {
      await windowManager.setFullScreen(value);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> wasFullScreen() async {
    try {
      return await SettingsStore.get(_setting) == '1';
    } catch (_) {
      return false;
    }
  }

  Future<void> remember(bool fullScreen) async {
    try {
      await SettingsStore.set(_setting, fullScreen ? '1' : '0');
    } catch (_) {
      // 记不住不影响看图
    }
  }
}

/// 大图最多解码成这么多像素（RGBA 约 128 MB），最长边不超过 [kMaxDecodeSide]。
const int kMaxDecodePixels = 32 * 1024 * 1024;
const int kMaxDecodeSide = 8192;

/// 一张 [natural] 大小的图该解码成多大；不需要缩小时返回 null。
Size? boundedDecodeSize(Size natural) {
  final k = math.min(
    kMaxDecodeSide / natural.longestSide,
    math.sqrt(kMaxDecodePixels / (natural.width * natural.height)),
  );
  if (k >= 1) return null;
  return Size(
    math.max(1, (natural.width * k).floorToDouble()),
    math.max(1, (natural.height * k).floorToDouble()),
  );
}

/// 只读文件头里的宽高，不解码。
Future<Size> readImageSize(String path) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

/// 图片摆在哪、放多大。全是纯计算，便于单独测试。
///
/// 缩放比例是“一个图片像素占多少逻辑像素”；偏移是图片中心离窗口中心多远。
class ViewerGeometry {
  const ViewerGeometry({
    required this.viewport,
    required this.natural,
    required this.pixelRatio,
  });

  final Size viewport;
  final Size natural;
  final double pixelRatio;

  static const double maxZoom = 8;

  /// 原始大小：一个图片像素对一个屏幕像素。
  double get actual => 1 / pixelRatio;

  /// 适应窗口；比窗口小的图不放大。
  double get fit => math.min(
    actual,
    math.min(
      viewport.width / natural.width,
      viewport.height / natural.height,
    ),
  );

  double get max => actual * maxZoom;

  double clampScale(double scale) => scale.clamp(fit, max);

  /// 图片最多能拖多远。以“适应窗口”时的大小为准，这样从那里开始放大，
  /// 鼠标所在的点始终不动。
  Offset clampOffset(Offset offset, double scale) {
    final dx = natural.width * (scale - fit) / 2;
    final dy = natural.height * (scale - fit) / 2;
    return Offset(offset.dx.clamp(-dx, dx), offset.dy.clamp(-dy, dy));
  }

  Rect rect(double scale, Offset offset) => Rect.fromCenter(
    center: viewport.center(offset),
    width: natural.width * scale,
    height: natural.height * scale,
  );

  /// 把比例换成 [to]，[focal]（窗口里的位置）下面的那个点不动。
  Offset zoomOffset(Offset focal, double from, Offset offset, double to) {
    final before = rect(from, offset);
    // 指在图片外面时，以最近的边为准
    final anchor =
        Offset(
          focal.dx.clamp(before.left, before.right),
          focal.dy.clamp(before.top, before.bottom),
        ) -
        viewport.center(Offset.zero);
    return clampOffset(anchor + (offset - anchor) * (to / from), to);
  }
}

/// 正在被大图“拿走”的缩略图；那张缩略图在展开和收回期间不画自己。
final ValueNotifier<Object?> hiddenThumb = ValueNotifier<Object?>(null);

/// 从 [origin]（缩略图的全局位置）展开看大图。关闭动画播完才返回。
///
/// [token] 是缩略图自己，见 [hiddenThumb]。
Future<void> showImageViewer(
  BuildContext context, {
  required List<ViewerImage> images,
  required int initial,
  required BusyController Function(ViewerImage image) busyOf,
  required Future<void> Function(ViewerImage image) onCopy,
  required Future<void> Function(ViewerImage image) onSave,
  Rect? origin,
  Object? token,
  ViewerWindow window = const ViewerWindow(),
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  // 通话条在导航器上面，位置要换算成导航器里的
  final box = navigator.context.findRenderObject() as RenderBox?;
  final local = origin == null || box == null
      ? origin
      : origin.shift(-box.localToGlobal(Offset.zero));
  // 用对话框的路由，不用页面的：页面路由的第一帧是藏着的，会晚一帧才有反应
  final route = RawDialogRoute<void>(
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    transitionBuilder: (context, animation, _, child) => child,
    // 看图时周围始终是暗的，不跟着系统切换
    pageBuilder: (context, animation, _) => Theme(
      data: AppTheme.dark,
      child: ImageViewer(
        images: images,
        initial: initial,
        busyOf: busyOf,
        onCopy: onCopy,
        onSave: onSave,
        origin: local,
        token: token,
        window: window,
        animation: animation,
      ),
    ),
  );
  unawaited(navigator.push(route));
  await route.completed;
  if (hiddenThumb.value == token) hiddenThumb.value = null;
}

class ImageViewer extends StatefulWidget {
  const ImageViewer({
    super.key,
    required this.images,
    required this.initial,
    required this.busyOf,
    required this.onCopy,
    required this.onSave,
    required this.animation,
    this.origin,
    this.token,
    this.window = const ViewerWindow(),
  });

  final List<ViewerImage> images;
  final int initial;
  final BusyController Function(ViewerImage image) busyOf;
  final Future<void> Function(ViewerImage image) onCopy;
  final Future<void> Function(ViewerImage image) onSave;
  final Rect? origin;
  final Object? token;
  final ViewerWindow window;

  /// 展开和收回的进度。
  final Animation<double> animation;

  /// 鼠标不动多久后隐去工具栏。
  static const idle = Duration(seconds: 2);

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer>
    with SingleTickerProviderStateMixin {
  late int _index = widget.initial;

  /// 图片的真实像素大小；还没读到时为 null。
  Size? _natural;
  ImageProvider? _full;
  bool _failed = false;

  /// null 表示适应窗口：窗口大小变了也一直适应。
  double? _scale;
  Offset _offset = Offset.zero;
  Size _viewport = Size.zero;
  Size? _openedAt;

  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..addListener(_onGlide);
  ({double fromScale, Offset from, double toScale, Offset to})? _gliding;

  double _gestureScale = 1;
  Duration _downAt = Duration.zero;
  Duration? _lastTapAt;
  Offset _lastTap = Offset.zero;

  bool _fullScreen = false;
  bool _toolbar = true;
  bool _overToolbar = false;
  bool _closing = false;
  Timer? _hide;

  ViewerImage get _image => widget.images[_index];

  /// 这张图能不能从缩略图展开、收回到缩略图。
  bool get _canFly => widget.origin != null && _index == widget.initial;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onAnimation);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _canFly) hiddenThumb.value = widget.token;
    });
    _load();
    _wake();
    unawaited(_restoreFullScreen());
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onAnimation);
    _hide?.cancel();
    _glide.dispose();
    unawaited(_full?.evict());
    if (_fullScreen) unawaited(widget.window.setFullScreen(false));
    super.dispose();
  }

  void _onAnimation(AnimationStatus status) {
    if (mounted) setState(() {});
  }

  // --- 图片 -----------------------------------------------------------------

  void _load() {
    final image = _image;
    unawaited(_full?.evict());
    _natural = null;
    _full = null;
    _failed = false;
    _scale = null;
    _offset = Offset.zero;
    _glide.stop();
    _gliding = null;
    unawaited(() async {
      Size? size;
      try {
        size = await readImageSize(image.path);
      } catch (_) {
        // 文件没了或者不是图片
      }
      if (!mounted || image.id != _image.id) return;
      setState(() {
        if (size == null || size.isEmpty) {
          _failed = true;
          return;
        }
        _natural = size;
        final file = FileImage(File(image.path));
        final bounded = boundedDecodeSize(size);
        _full = bounded == null
            ? file
            : ResizeImage(
                file,
                width: bounded.width.toInt(),
                height: bounded.height.toInt(),
              );
      });
    }());
  }

  void _go(int step) {
    final next = _index + step;
    if (next < 0 || next >= widget.images.length || _closing) return;
    setState(() {
      _index = next;
      _load();
    });
    hiddenThumb.value = _canFly ? widget.token : null;
  }

  /// 真实大小还没读到时，按缩略图估一个，好让展开动画下一帧就开始。
  Size? get _sizeOrGuess {
    final natural = _natural;
    if (natural != null) return natural;
    final origin = widget.origin;
    if (origin == null || !_canFly || origin.isEmpty) return null;
    final small =
        origin.width < kThumbWidth - 1 && origin.height < kThumbHeight - 1;
    return small ? origin.size : origin.size * 100;
  }

  ViewerGeometry? get _geometry {
    final size = _sizeOrGuess;
    if (size == null || _viewport.isEmpty) return null;
    return ViewerGeometry(
      viewport: _viewport,
      natural: size,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
  }

  // --- 缩放和拖动 -------------------------------------------------------------

  void _setView(ViewerGeometry g, double scale, Offset offset) {
    final to = g.clampScale(scale);
    // 回到最小就算“适应窗口”
    final fits = (to - g.fit).abs() < g.fit * 1e-6;
    setState(() {
      _scale = fits ? null : to;
      _offset = fits ? Offset.zero : g.clampOffset(offset, to);
    });
  }

  void _stopGlide() {
    _glide.stop();
    _gliding = null;
  }

  void _onGlide() {
    final glide = _gliding;
    final g = _geometry;
    if (glide == null || g == null) return;
    final t = Curves.easeOutCubic.transform(_glide.value);
    _setView(
      g,
      ui.lerpDouble(glide.fromScale, glide.toScale, t)!,
      Offset.lerp(glide.from, glide.to, t)!,
    );
    if (_glide.isCompleted) _gliding = null;
  }

  /// 平滑地缩放到 [to]，[focal] 下面的点不动；不给就以窗口中心为准。
  void _zoomTo(double to, {Offset? focal}) {
    final g = _geometry;
    if (g == null || _natural == null) return;
    final from = _scale ?? g.fit;
    final target = g.clampScale(to);
    _gliding = (
      fromScale: from,
      from: _offset,
      toScale: target,
      to: g.zoomOffset(
        focal ?? _viewport.center(Offset.zero),
        from,
        _offset,
        target,
      ),
    );
    unawaited(_glide.forward(from: 0));
  }

  void _zoomBy(double factor) {
    final g = _geometry;
    if (g == null) return;
    // 连着按时在上一次的目标上接着放大
    _zoomTo((_gliding?.toScale ?? _scale ?? g.fit) * factor);
  }

  void _onScroll(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final g = _geometry;
      if (g == null || _natural == null) return;
      _stopGlide();
      final from = _scale ?? g.fit;
      final dy = (event as PointerScrollEvent).scrollDelta.dy;
      final to = g.clampScale(from * math.exp(-dy / 400));
      _setView(g, to, g.zoomOffset(event.localPosition, from, _offset, to));
      _wake();
    });
  }

  void _onScaleStart(ScaleStartDetails details) {
    _stopGlide();
    _gestureScale = _scale ?? _geometry?.fit ?? 1;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final g = _geometry;
    if (g == null || _natural == null) return;
    final from = _scale ?? g.fit;
    final to = g.clampScale(_gestureScale * details.scale);
    final moved = g.zoomOffset(details.localFocalPoint, from, _offset, to);
    _setView(g, to, moved + details.focalPointDelta);
  }

  // --- 点击 -----------------------------------------------------------------

  void _onTapUp(TapUpDetails details) {
    final at = _downAt;
    final last = _lastTapAt;
    final isDouble =
        last != null &&
        at - last < kDoubleTapTimeout &&
        (details.localPosition - _lastTap).distance < kDoubleTapSlop;
    _lastTapAt = isDouble ? null : at;
    _lastTap = details.localPosition;

    final g = _geometry;
    final onImage =
        g != null &&
        !_failed &&
        g.rect(_scale ?? g.fit, _offset).contains(details.localPosition);
    if (!onImage) {
      // 双击缩略图打开时，第二下会落在这里，展开完之前不算
      if (widget.animation.isCompleted) _close();
      return;
    }
    if (!isDouble) return;
    if (_scale != null) {
      _zoomTo(g.fit);
    } else {
      _zoomTo(g.actual, focal: details.localPosition);
    }
  }

  // --- 工具栏 ---------------------------------------------------------------

  /// 有动静就显示工具栏，过一会儿再隐去。
  void _wake() {
    _hide?.cancel();
    if (!_toolbar && mounted) setState(() => _toolbar = true);
    _hide = Timer(ImageViewer.idle, () {
      if (!mounted) return;
      if (_overToolbar || widget.busyOf(_image).running) {
        _wake();
        return;
      }
      setState(() => _toolbar = false);
    });
  }

  // --- 全屏和关闭 -------------------------------------------------------------

  Future<void> _restoreFullScreen() async {
    if (await widget.window.wasFullScreen() && mounted && !_closing) {
      await _setFullScreen(true);
    }
  }

  Future<void> _setFullScreen(bool value) async {
    if (_fullScreen == value) return;
    setState(() => _fullScreen = value);
    final ok = await widget.window.setFullScreen(value);
    if (!mounted) {
      // 切换途中被关掉了
      if (ok && value) unawaited(widget.window.setFullScreen(false));
      return;
    }
    if (!ok) setState(() => _fullScreen = !value);
  }

  void _toggleFullScreen() {
    final next = !_fullScreen;
    unawaited(_setFullScreen(next));
    unawaited(widget.window.remember(next));
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    _wake();
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final once = event is KeyDownEvent;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        if (!once) break;
        // Esc 退出全屏不算改了习惯，下次打开还是全屏
        _fullScreen ? unawaited(_setFullScreen(false)) : _close();
      case LogicalKeyboardKey.arrowLeft:
        _go(-1);
      case LogicalKeyboardKey.arrowRight:
        _go(1);
      case LogicalKeyboardKey.equal ||
          LogicalKeyboardKey.add ||
          LogicalKeyboardKey.numpadAdd:
        _zoomBy(1.25);
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        _zoomBy(1 / 1.25);
      case LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0:
        final g = _geometry;
        if (g != null) _zoomTo(g.fit);
      case LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1:
        final g = _geometry;
        if (g != null) _zoomTo(g.actual);
      case LogicalKeyboardKey.keyF || LogicalKeyboardKey.f11:
        if (once) _toggleFullScreen();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // --- 画 -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // 自带一个 Scaffold：复制、另存的提示要显示在大图上面，而不是被它挡住。
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _wake(),
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewport = constraints.biggest;
              _openedAt ??= _viewport;
              return AnimatedBuilder(
                animation: widget.animation,
                builder: (context, _) => _buildStage(context),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildStage(BuildContext context) {
    final t = Curves.easeOutCubic.transform(widget.animation.value);
    final closing = widget.animation.status == AnimationStatus.reverse;
    // 窗口大小变过（例如刚退出全屏），缩略图已经不在原处，只淡出
    final fly = _canFly && _openedAt == _viewport;
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(
          opacity: t,
          child: ColoredBox(color: context.colors.bg),
        ),
        Listener(
          onPointerDown: (event) => _downAt = event.timeStamp,
          onPointerSignal: _onScroll,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _onTapUp,
            onSecondaryTapUp: (details) => showChatImageMenu(
              context,
              details.globalPosition,
              onCopy: _copy,
              onSave: _save,
            ),
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            child: MouseRegion(
              cursor: _scale == null
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.move,
              child: Opacity(
                opacity: closing && !fly ? t : 1,
                child: _buildImage(context, fly ? t : 1),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Opacity(opacity: t, child: _buildToolbar()),
        ),
      ],
    );
  }

  Widget _buildImage(BuildContext context, double t) {
    if (_failed) {
      return Center(
        child: Text('无法打开这张图片', style: TextStyle(color: context.colors.text2)),
      );
    }
    final g = _geometry;
    if (g == null) return const SizedBox.expand();
    final target = g.rect(_scale ?? g.fit, _offset);
    final rect = t < 1 ? Rect.lerp(widget.origin, target, t)! : target;
    final thumb = Image(
      image: chatThumbProvider(
        _image.path,
        MediaQuery.devicePixelRatioOf(context),
      ),
      fit: BoxFit.fill,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
    );
    final full = _full;
    return ClipRect(
      child: Stack(
        children: [
          Positioned.fromRect(
            rect: rect,
            child: Semantics(
              image: true,
              label: _image.name,
              child: full == null
                  ? thumb
                  : Image(
                      key: ValueKey(_image.id),
                      image: full,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                      // 清晰的解码好之前一直画缩略图，同一帧里换过去
                      frameBuilder: (context, child, frame, _) =>
                          frame == null ? thumb : child,
                      errorBuilder: (context, error, stack) => Center(
                        child: Text(
                          '无法打开这张图片',
                          style: TextStyle(color: context.colors.text2),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _copy() {
    final image = _image;
    unawaited(
      widget
          .busyOf(image)
          .run(() => widget.onCopy(image), system: true, tag: kCopyImageLabel),
    );
  }

  void _save() {
    final image = _image;
    unawaited(
      widget
          .busyOf(image)
          .run(() => widget.onSave(image), system: true, tag: kSaveImageLabel),
    );
  }

  Widget _buildToolbar() {
    final image = _image;
    final g = _geometry;
    final percent = g == null || _natural == null
        ? ''
        : '${((_scale ?? g.fit) / g.actual * 100).round()}%';
    final busy = widget.busyOf(image);
    final info = TextStyle(
      color: context.colors.text2,
      fontSize: 12.5,
      fontFeatures: AppTheme.tabularFigures,
    );
    return IgnorePointer(
      ignoring: !_toolbar,
      child: AnimatedOpacity(
        key: const ValueKey('viewer-toolbar'),
        opacity: _toolbar ? 1 : 0,
        duration: Motion.medium,
        child: MouseRegion(
          onEnter: (_) => _overToolbar = true,
          onExit: (_) => _overToolbar = false,
          child: Container(
            height: 48,
            padding: const EdgeInsets.only(left: 16, right: 8),
            color: context.colors.overlay,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    image.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.colors.text,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Text('${_index + 1} / ${widget.images.length}', style: info),
                SizedBox(
                  width: 56,
                  child: Text(percent, textAlign: TextAlign.right, style: info),
                ),
                const SizedBox(width: 12),
                BusyIconButton(
                  icon: Icons.copy_outlined,
                  tooltip: kCopyImageLabel,
                  iconSize: 18,
                  controller: busy,
                  busyTag: kCopyImageLabel,
                  system: true,
                  onRun: () => widget.onCopy(image),
                ),
                BusyIconButton(
                  icon: Icons.save_alt,
                  tooltip: kSaveImageLabel,
                  iconSize: 18,
                  controller: busy,
                  busyTag: kSaveImageLabel,
                  system: true,
                  onRun: () => widget.onSave(image),
                ),
                TermIconButton(
                  icon: _fullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  tooltip: _fullScreen ? '退出全屏（F）' : '全屏（F）',
                  onPressed: _toggleFullScreen,
                ),
                TermIconButton(
                  icon: Icons.close,
                  tooltip: '关闭（Esc）',
                  onPressed: _close,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
