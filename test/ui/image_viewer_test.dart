import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';
import 'package:whisper/ui/chat_images.dart';
import 'package:whisper/ui/image_viewer.dart';

const _window = Size(1000, 700);

void main() {
  late Directory dir;
  late BusyGroup busy;
  late _FakeWindow window;
  late List<String> calls;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('whisper_viewer_');
    busy = BusyGroup();
    window = _FakeWindow();
    calls = [];
    imageCache.clear();
  });

  tearDown(() async {
    busy.dispose();
    await dir.delete(recursive: true);
  });

  Future<ViewerImage> image(
    WidgetTester tester,
    String name,
    int width,
    int height, [
    Color color = const Color(0xFF3366AA),
  ]) async {
    final path = '${dir.path}/$name';
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = color,
      );
      final picture = await recorder.endRecording().toImage(width, height);
      final png = await picture.toByteData(format: ui.ImageByteFormat.png);
      File(path).writeAsBytesSync(png!.buffer.asUint8List());
    });
    return ViewerImage(id: name, path: path, name: name);
  }

  /// 当前这张图画在哪。
  Rect shown(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(ImageViewer),
          matching: find.byWidgetPredicate(
            (widget) => widget is Semantics && widget.properties.image == true,
          ),
        )
        .first,
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> open(
    WidgetTester tester,
    List<ViewerImage> images, {
    int initial = 0,
    bool tap = true,
  }) async {
    tester.view.physicalSize = _window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Builder(
            builder: (context) => Align(
              alignment: Alignment.bottomLeft,
              child: ChatImageThumb(
                path: images[initial].path,
                name: images[initial].name,
                onOpen: (rect, token) => showImageViewer(
                  context,
                  images: images,
                  initial: initial,
                  busyOf: (image) => busy.of(image.id),
                  onCopy: (image) async => calls.add('copy ${image.id}'),
                  onSave: (image) async => calls.add('save ${image.id}'),
                  origin: rect,
                  token: token,
                  window: window,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    if (!tap) return;
    await tester.tap(find.byType(ChatImageThumb));
    await tester.pump();
  }

  Future<void> scroll(WidgetTester tester, Offset at, double dy) async {
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(at));
    await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
    await tester.pump();
  }

  testWidgets('从缩略图展开到铺满整个窗口', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    await open(tester, [a]);
    final thumb = tester.getRect(find.byType(ChatImageThumb));
    // 第一帧就在原位置，之后变大
    expect(shown(tester).width, closeTo(thumb.width, 1));
    expect(shown(tester).left, closeTo(thumb.left, 1));
    await settle(tester);
    expect(tester.getSize(find.byType(ImageViewer)), _window);
    expect(shown(tester), const Rect.fromLTWH(0, 100, 1000, 500));
    expect(find.text('a.png'), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
  });

  testWidgets('比窗口小的图按原始大小，不放大', (tester) async {
    await open(tester, [await image(tester, 's.png', 200, 100)]);
    await settle(tester);
    expect(shown(tester).size, const Size(200, 100));
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('滚轮缩放时鼠标所在的点不动；最大 8 倍；缩到底回到适应窗口', (tester) async {
    await open(tester, [await image(tester, 'a.png', 2000, 1000)]);
    await settle(tester);
    const at = Offset(130, 480);
    Offset under() {
      final rect = shown(tester);
      return Offset(
        (at.dx - rect.left) / rect.width,
        (at.dy - rect.top) / rect.height,
      );
    }

    final before = under();
    for (var i = 0; i < 4; i++) {
      await scroll(tester, at, -100);
      expect(under().dx, closeTo(before.dx, 1e-6));
      expect(under().dy, closeTo(before.dy, 1e-6));
    }
    expect(shown(tester).width, greaterThan(2000));
    for (var i = 0; i < 40; i++) {
      await scroll(tester, at, -100);
    }
    expect(shown(tester).width, closeTo(16000, 0.01));
    expect(under().dx, closeTo(before.dx, 1e-6));
    for (var i = 0; i < 40; i++) {
      await scroll(tester, at, 100);
    }
    expect(shown(tester), const Rect.fromLTWH(0, 100, 1000, 500));
  });

  testWidgets('双击在适应窗口和原始大小之间切换；放大后能拖', (tester) async {
    await open(tester, [await image(tester, 'a.png', 2000, 1000)]);
    await settle(tester);
    const at = Offset(500, 350);
    Future<void> doubleClick() async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await settle(tester);
    }

    await doubleClick();
    expect(shown(tester).size, const Size(2000, 1000));
    final before = shown(tester);
    await tester.dragFrom(at, const Offset(-200, 0));
    await tester.pump();
    expect(shown(tester).left, lessThan(before.left - 100));
    await doubleClick();
    expect(shown(tester).size, const Size(1000, 500));
  });

  testWidgets('键盘：+ − 0 1 缩放，← → 翻页到头停住', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    final b = await image(tester, 'b.png', 300, 300);
    await open(tester, [a, b]);
    await settle(tester);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await settle(tester);
    }

    await press(LogicalKeyboardKey.digit1);
    expect(shown(tester).width, closeTo(2000, 0.01));
    await press(LogicalKeyboardKey.equal);
    expect(shown(tester).width, closeTo(2500, 0.01));
    await press(LogicalKeyboardKey.minus);
    expect(shown(tester).width, closeTo(2000, 0.01));
    await press(LogicalKeyboardKey.digit0);
    expect(shown(tester).width, closeTo(1000, 0.01));

    await press(LogicalKeyboardKey.arrowRight);
    expect(find.text('b.png'), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    expect(shown(tester).size, const Size(300, 300));
    await press(LogicalKeyboardKey.arrowRight);
    expect(find.text('2 / 2'), findsOneWidget);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(find.text('a.png'), findsOneWidget);
    expect(shown(tester).size, const Size(1000, 500));
  });

  testWidgets('全屏：F 切换并记住；Esc 先退出全屏再关闭，不改记住的方式', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    await open(tester, [a]);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(window.full, isTrue);
    expect(window.remembered, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(window.full, isFalse);
    expect(find.byType(ImageViewer), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);

    // 下次打开沿用全屏；直接关掉也会退出全屏
    await tester.tap(find.byType(ChatImageThumb));
    await settle(tester);
    expect(window.full, isTrue);
    await tester.tap(find.byTooltip('关闭（Esc）'));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expect(window.full, isFalse);
  });

  group('看图时的窗口', () {
    final viewer = find.byType(ImageViewer);

    /// 底色的不透明度。
    double backdrop(WidgetTester tester) => tester
        .widget<Opacity>(
          find.descendant(of: viewer, matching: find.byType(Opacity)).first,
        )
        .opacity;

    /// 正在收回。
    bool leaving(WidgetTester tester) =>
        tester.widget<ImageViewer>(viewer).animation.status ==
        AnimationStatus.reverse;

    /// 打开一张图，窗口的画面大小跟着 [window] 走。
    Future<void> openIn(WidgetTester tester, {bool maximized = false}) async {
      window.maximized = maximized;
      final a = await image(tester, 'a.png', 2000, 1000);
      await open(tester, [a], tap: false);
      window
        ..view = tester.view
        ..resize();
      await settle(tester);
      await tester.tap(find.byType(ChatImageThumb));
      await tester.pump();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.tap(find.byTooltip('关闭（Esc）'));
      await settle(tester);
      expect(viewer, findsNothing);
      expect(hiddenThumb.value, isNull);
    }

    for (final (name, before, during, wanted, size) in [
      (
        '普通 → 最大化 → 还是普通',
        false,
        (_FakeWindow w) => w.maximized = true,
        ['取消最大化'],
        _window,
      ),
      (
        '最大化 → 还原成普通 → 重新最大化',
        true,
        (_FakeWindow w) => w.maximized = false,
        ['最大化'],
        const Size(1600, 900),
      ),
      (
        '普通 → 拖大 → 保持拖完的样子',
        false,
        (_FakeWindow w) => w.normal = const Size(1200, 800),
        <String>[],
        const Size(1200, 800),
      ),
    ]) {
      testWidgets(name, (tester) async {
        await openIn(tester, maximized: before);
        await settle(tester);
        during(window);
        window.resize();
        await settle(tester);
        await close(tester);
        expect(window.changes, wanted);
        expect(window.maximized, before);
        expect(tester.view.physicalSize, size);
      });
    }

    for (final (name, before, first) in [
      ('普通 → 全屏 → 还是普通', false, false),
      ('普通 → 最大化 → 全屏 → 还是普通', false, true),
      ('最大化 → 全屏 → 还是最大化', true, true),
    ]) {
      testWidgets(name, (tester) async {
        await openIn(tester, maximized: before);
        await settle(tester);
        window
          ..maximized = first
          ..resize();
        await settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await settle(tester);
        expect(tester.view.physicalSize, const Size(1600, 960));
        await close(tester);
        // 先退全屏，再管最大化
        expect(window.changes, ['全屏', '退出全屏', if (first && !before) '取消最大化']);
        expect(window.full, isFalse);
        expect(window.maximized, before);
        // 全屏下次沿用，最大化不沿用
        expect(window.remembered, isTrue);
      });
    }

    testWidgets('上次是全屏：展开完、底色不透明了才切', (tester) async {
      window.remembered = true;
      await openIn(tester);
      expect(window.changes, isEmpty);
      for (var i = 0; i < 40 && window.changes.isEmpty; i++) {
        final before = backdrop(tester);
        await tester.pump(const Duration(milliseconds: 16));
        if (window.changes.isEmpty) continue;
        expect(before, greaterThan(0.9));
        expect(backdrop(tester), 1);
      }
      expect(window.changes, ['全屏']);
      await settle(tester);
      await close(tester);
    });

    testWidgets('展开途中按 F：也等展开完', (tester) async {
      await openIn(tester);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(backdrop(tester), lessThan(1));
      expect(window.changes, isEmpty);
      await settle(tester);
      expect(window.changes, ['全屏']);
      await close(tester);
    });

    testWidgets('全屏时关闭：画面大小变回来之前底色不透明、工具栏隐去；之后飞回缩略图', (tester) async {
      await openIn(tester);
      final thumb = tester.getRect(find.byType(ChatImageThumb));
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await settle(tester);
      window.view = null; // 窗口慢一点才变
      await tester.tap(find.byTooltip('关闭（Esc）'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(window.changes, ['全屏', '退出全屏']);
        expect(backdrop(tester), 1);
        expect(leaving(tester), isFalse);
        expect(shown(tester).isEmpty, isFalse);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('viewer-toolbar')),
              )
              .opacity,
          0,
        );
      }
      // 等的时候再怎么按都没用
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.tapAt(const Offset(800, 950));
      await tester.pump();
      expect(leaving(tester), isFalse);
      expect(window.remembered, isTrue);

      tester.view.physicalSize = _window;
      await tester.pump();
      expect(leaving(tester), isTrue);
      var last = shown(tester);
      for (var i = 0; i < 40 && viewer.evaluate().isNotEmpty; i++) {
        last = shown(tester);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(last.width, closeTo(thumb.width, 60));
      expect(last.left, closeTo(thumb.left, 10));
      await settle(tester);
      expect(viewer, findsNothing);
      expect(find.byType(ChatImageThumb), findsOneWidget, reason: '只关了一次');
      expect(window.changes, ['全屏', '退出全屏']);
    });

    testWidgets('画面大小一直不变：400 毫秒后照样淡出', (tester) async {
      await openIn(tester);
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await settle(tester);
      window.view = null;
      await tester.tap(find.byTooltip('关闭（Esc）'));
      await tester.pump(const Duration(milliseconds: 390));
      expect(leaving(tester), isFalse);
      await tester.pump(const Duration(milliseconds: 20));
      expect(leaving(tester), isTrue);
      await settle(tester);
      expect(viewer, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窗口没变过：点关闭马上收回，不碰窗口', (tester) async {
      await openIn(tester);
      await settle(tester);
      final reads = window.reads;
      await tester.tap(find.byTooltip('关闭（Esc）'));
      expect(leaving(tester), isTrue);
      expect(window.reads, reads, reason: '连状态都不用读');
      await settle(tester);
      expect(viewer, findsNothing);
      expect(window.changes, isEmpty);
    });

    testWidgets('切全屏途中关闭：等它切完再退出来', (tester) async {
      await openIn(tester);
      await settle(tester);
      final hold = window.hold = Completer<void>();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape); // 退出全屏
      await tester.sendKeyEvent(LogicalKeyboardKey.escape); // 关闭
      await tester.pump(const Duration(milliseconds: 100));
      expect(leaving(tester), isFalse);
      window.hold = null;
      hold.complete();
      await settle(tester);
      expect(viewer, findsNothing);
      expect(window.full, isFalse);
      expect(window.changes, ['全屏', '退出全屏']);
    });

    testWidgets('切全屏一直没回应：也关得掉；晚一点切好了还会退出来', (tester) async {
      await openIn(tester);
      await settle(tester);
      final hold = window.hold = Completer<void>();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      await tester.tap(find.byTooltip('关闭（Esc）'));
      await tester.pump(const Duration(milliseconds: 410));
      await settle(tester);
      expect(viewer, findsNothing);
      window.hold = null;
      hold.complete();
      await settle(tester);
      expect(window.full, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('读状态出错：全屏照样退出、关掉', (tester) async {
      window.broken = true;
      await openIn(tester);
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await settle(tester);
      await close(tester);
      expect(window.full, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('不走正常关闭、页面整个没了：窗口也还原', (tester) async {
      await openIn(tester);
      await settle(tester);
      window
        ..maximized = true
        ..resize();
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      expect(window.changes, ['全屏', '退出全屏', '取消最大化']);
      expect(tester.view.physicalSize, _window);
      hiddenThumb.value = null;
    });
  });

  testWidgets('点空白处关闭，点图片不关', (tester) async {
    await open(tester, [await image(tester, 'a.png', 2000, 1000)]);
    await settle(tester);
    await tester.tapAt(const Offset(500, 350));
    await settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);
    await tester.tapAt(const Offset(500, 660));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expect(hiddenThumb.value, isNull);
  });

  testWidgets('双击缩略图打开：第二下落在空白处也不会马上关掉', (tester) async {
    await open(tester, [await image(tester, 's.png', 100, 60)]);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(const Offset(20, 680));
    await settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);
  });

  testWidgets('工具栏两秒不动就隐去，动一下又出来', (tester) async {
    await open(tester, [await image(tester, 'a.png', 2000, 1000)]);
    await settle(tester);
    double opacity() => tester
        .widget<AnimatedOpacity>(find.byKey(const ValueKey('viewer-toolbar')))
        .opacity;
    expect(opacity(), 1);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(opacity(), 0);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 400));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(420, 400));
    await tester.pump();
    expect(opacity(), 1);
  });

  testWidgets('工具栏的复制、另存；连点只执行一次', (tester) async {
    await open(tester, [await image(tester, 'a.png', 2000, 1000)]);
    await settle(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip(kCopyImageLabel));
    }
    await settle(tester);
    expect(calls, ['copy a.png']);
    await tester.tap(find.byTooltip(kSaveImageLabel));
    await settle(tester);
    expect(calls, ['copy a.png', 'save a.png']);
  });

  final next = find.byTooltip('下一张（→）');
  final previous = find.byTooltip('上一张（←）');

  /// 正画着的是哪张。
  String drawn(WidgetTester tester) => tester
      .widgetList<Semantics>(
        find.descendant(
          of: find.byType(ImageViewer),
          matching: find.byWidgetPredicate(
            (widget) => widget is Semantics && widget.properties.image == true,
          ),
        ),
      )
      .first
      .properties
      .label!;

  double arrowOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const ValueKey('viewer-next')))
      .opacity;

  testWidgets('只有一张图时没有箭头', (tester) async {
    await open(tester, [await image(tester, 'a.png', 2000, 1000)]);
    await settle(tester);
    expect(next, findsNothing);
    expect(previous, findsNothing);
  });

  testWidgets('点箭头换图，文件名和序号同一帧就变；放大后换图回到适应窗口', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    final b = await image(tester, 'b.png', 300, 300);
    await open(tester, [a, b]);
    await settle(tester);
    // 圆形直径 44，离边 16，上下居中
    final circle = find.descendant(
      of: next,
      matching: find.byType(AnimatedContainer),
    );
    expect(
      tester.getRect(circle),
      Rect.fromCenter(
        center: const Offset(1000 - 16 - 22, 350),
        width: 44,
        height: 44,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await settle(tester);
    expect(shown(tester).width, closeTo(2000, 0.01));

    await tester.tap(next);
    await tester.pump();
    expect(find.text('b.png'), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    await settle(tester);
    expect(drawn(tester), 'b.png');
    expect(shown(tester).size, const Size(300, 300));

    await tester.tap(previous);
    await tester.pump();
    expect(find.text('1 / 2'), findsOneWidget);
    await settle(tester);
    expect(shown(tester).size, const Size(1000, 500));
  });

  testWidgets('到头的箭头留着、吃掉点击；点偏一点也不关闭', (tester) async {
    // 图很小，箭头周围全是点了会关闭的空白处
    final a = await image(tester, 'a.png', 200, 100);
    final b = await image(tester, 'b.png', 300, 300);
    await open(tester, [a, b]);
    await settle(tester);
    for (final (arrow, edge) in [(next, 999.0), (previous, 0.0)]) {
      for (var i = 0; i < 4; i++) {
        await tester.tap(arrow, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 30));
      }
      final area = tester.getRect(arrow);
      expect(area.width, greaterThanOrEqualTo(64));
      expect(area.height, greaterThanOrEqualTo(96));
      for (final at in [
        area.topLeft + const Offset(1, 1),
        area.bottomRight - const Offset(1, 1),
        Offset(edge, 350),
      ]) {
        await tester.tapAt(at);
        await settle(tester);
        expect(find.byType(ImageViewer), findsOneWidget, reason: '$at');
      }
      expect(find.text(arrow == next ? '2 / 2' : '1 / 2'), findsOneWidget);
    }
    // 箭头外面还是空白处
    await tester.tapAt(tester.getRect(next).topCenter - const Offset(0, 5));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('连点两下走两张，不当成双击放大', (tester) async {
    final images = [
      for (final name in ['a.png', 'b.png', 'c.png'])
        await image(tester, name, 2000, 1000),
    ];
    await open(tester, images);
    await settle(tester);
    await tester.tap(next);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(next);
    await settle(tester);
    expect(find.text('3 / 3'), findsOneWidget);
    expect(drawn(tester), 'c.png');
    expect(shown(tester).size, const Size(1000, 500));
  });

  testWidgets('双击缩略图打开：第二下落在箭头上也不翻页', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    await open(tester, [a, await image(tester, 'b.png', 300, 300)]);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(next);
    await settle(tester);
    expect(find.text('1 / 2'), findsOneWidget);
  });

  testWidgets('箭头两秒不动就隐去，隐去后不挡下面；停在箭头上不隐去', (tester) async {
    final a = await image(tester, 'a.png', 200, 100);
    await open(tester, [a, await image(tester, 'b.png', 200, 100)]);
    await settle(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 400));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(next));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.pump(ImageViewer.idle);
    }
    await tester.pump();
    expect(arrowOpacity(tester), 1);

    await mouse.moveTo(const Offset(500, 350));
    await tester.pump();
    await tester.pump(ImageViewer.idle);
    await tester.pump();
    expect(arrowOpacity(tester), 0);
    await tester.tapAt(tester.getCenter(next));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing, reason: '点到了下面的空白处');
  });

  testWidgets('鼠标停在箭头上滚轮照样缩放，鼠标下面的点不动', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    await open(tester, [a, await image(tester, 'b.png', 2000, 1000)]);
    await settle(tester);
    final at = tester.getCenter(next);
    double under() => (at.dx - shown(tester).left) / shown(tester).width;
    final before = under();
    await scroll(tester, at, -100);
    expect(shown(tester).width, greaterThan(1000));
    expect(under(), closeTo(before, 1e-6));
  });

  testWidgets('键盘：Tab 走到箭头按回车换图；到头后 ← 和 Esc 照样有效', (tester) async {
    final a = await image(tester, 'a.png', 2000, 1000);
    await open(tester, [a, await image(tester, 'b.png', 300, 300)]);
    await settle(tester);
    bool onNext() => tester
        .widgetList<FocusRing>(
          find.descendant(of: next, matching: find.byType(FocusRing)),
        )
        .any((ring) => ring.visible);
    for (var i = 0; i < 12 && !onNext(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onNext(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('换图时每一帧都有图；连翻时中间的图不会盖掉最后那张', (tester) async {
    const colors = [
      Color(0xFFCC3333),
      Color(0xFF33CC33),
      Color(0xFF3333CC),
      Color(0xFFCCCC33),
      Color(0xFF33CCCC),
    ];
    final images = [
      for (final (i, color) in colors.indexed)
        await image(tester, '$i.png', 1600, 1200, color),
    ];
    await open(tester, images);
    await settle(tester);

    /// 窗口中间那个点画的是第几张；-1 是哪张都不是。
    Future<int> center() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find
            .ancestor(
              of: find.byType(ImageViewer),
              matching: find.byType(RepaintBoundary),
            )
            .first,
      );
      final pixels = (await tester.runAsync<ByteData>(() async {
        final picture = await boundary.toImage();
        final data = await picture.toByteData();
        picture.dispose();
        return data!;
      }))!;
      final at = (350 * 1000 + 500) * 4;
      return colors.indexWhere(
        (color) => [color.r, color.g, color.b].indexed.every(
          (c) => (pixels.getUint8(at + c.$1) - c.$2 * 255).abs() < 4,
        ),
      );
    }

    expect(await center(), 0);
    // 相邻的早就备好了：点下去的那一帧就是新图
    await tester.tap(next);
    await tester.pump();
    expect(await center(), 1);

    // 不等，一口气翻到最后
    for (var i = 0; i < 3; i++) {
      await tester.tap(next);
    }
    await tester.pump();
    expect(find.text('5 / 5'), findsOneWidget);
    final seen = <int>[];
    for (var i = 0; i < 30; i++) {
      seen.add(await center());
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(seen, isNot(contains(-1)), reason: '没有空白帧：$seen');
    expect(seen.last, 4);
    // 第 4 张（序号 3）没有停过，晚到了也不画
    expect(seen, isNot(contains(3)));
    expect(seen.skipWhile((i) => i != 4).toSet(), {4});
  });

  testWidgets('打不开的图片还能继续往前往后翻', (tester) async {
    final bad = File('${dir.path}/bad.png')..writeAsStringSync('不是图片');
    await open(tester, [
      await image(tester, 'a.png', 200, 100),
      ViewerImage(id: 'bad', path: bad.path, name: 'bad.png'),
      await image(tester, 'c.png', 300, 300),
    ]);
    await settle(tester);
    await tester.tap(next);
    await settle(tester);
    expect(find.text('无法打开这张图片'), findsOneWidget);
    expect(find.text('bad.png'), findsOneWidget);
    await tester.tap(next);
    await settle(tester);
    expect(find.text('无法打开这张图片'), findsNothing);
    expect(shown(tester).size, const Size(300, 300));
    await tester.tap(previous);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(previous);
    await settle(tester);
    expect(drawn(tester), 'a.png');
    expect(tester.takeException(), isNull);
  });

  testWidgets('打不开的图片给说明', (tester) async {
    final a = await image(tester, 'a.png', 200, 100);
    final bad = File('${dir.path}/bad.png')..writeAsStringSync('不是图片');
    await open(tester, [
      a,
      ViewerImage(id: 'bad', path: bad.path, name: 'bad.png'),
    ]);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('无法打开这张图片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('特别大的图限制解码尺寸，比例不变', () {
    expect(boundedDecodeSize(const Size(4000, 3000)), isNull);
    final big = boundedDecodeSize(const Size(20000, 10000))!;
    expect(big.width * big.height, lessThanOrEqualTo(kMaxDecodePixels));
    expect(big.aspectRatio, closeTo(2, 0.001));
    final long = boundedDecodeSize(const Size(100, 30000))!;
    expect(long.height, kMaxDecodeSide);
    expect(long.width, greaterThanOrEqualTo(1));
  });
}

class _FakeWindow extends ViewerWindow {
  bool full = false;
  bool maximized = false;
  bool remembered = false;

  /// 给了就照着系统窗口改画面大小。
  TestFlutterView? view;

  /// 普通窗口时的大小；用户拖边框会改它。
  Size normal = _window;

  /// 改过窗口的调用，按顺序。
  final changes = <String>[];

  /// 给了就等它完成才切好全屏。
  Completer<void>? hold;

  /// 读过几次是不是最大化。
  int reads = 0;

  /// 读状态抛错。
  bool broken = false;

  Size get size => full
      ? const Size(1600, 960)
      : maximized
      ? const Size(1600, 900)
      : normal;

  void resize() => view?.physicalSize = size;

  @override
  Future<bool> setFullScreen(bool value) async {
    changes.add(value ? '全屏' : '退出全屏');
    await hold?.future;
    full = value;
    resize();
    return true;
  }

  @override
  Future<bool?> isMaximized() async {
    reads++;
    if (broken) throw StateError('读不到');
    return maximized;
  }

  @override
  Future<void> setMaximized(bool value) async {
    changes.add(value ? '最大化' : '取消最大化');
    maximized = value;
    resize();
  }

  @override
  Future<bool> wasFullScreen() async => remembered;

  @override
  Future<void> remember(bool fullScreen) async => remembered = fullScreen;
}
