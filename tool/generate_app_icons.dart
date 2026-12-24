// 生成应用图标：蓝色圆角方块、白色气泡，里面三个由大到小的点。
// 有未读时右上角多一个红点，外面一圈挖空成透明，深浅任务栏上都分得开。
//
// 用法（在仓库根目录）：
//     flutter test tool/generate_app_icons.dart
//
// 输出：
//     assets/icons/whisper.png、whisper_unread.png（256，Linux 托盘和窗口）
//     assets/icons/app_icon.ico、app_icon_unread.ico（Windows 托盘）
//     windows/runner/resources/app_icon.ico（Windows 程序图标）
//     packaging/linux/icons/whisper.png（Linux 安装包，256）
// whisper_blank.png / app_icon_blank.ico 是托盘闪烁用的全透明图，不由本脚本生成。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _top = Color(0xFF4F86E6);
const _bottom = Color(0xFF2D6FE0);
const _red = Color(0xFFF23B42);

/// `.ico` 里的各个尺寸。每个尺寸单独画，不从大图缩小。
const _icoSizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];

/// 在边长 [px] 的方框里画图标，坐标按 512 算。24 及以下用放大的简化版，没有点。
void paintIcon(Canvas canvas, double px, {required bool unread}) {
  final small = px <= 24;
  canvas.save();
  canvas.scale(px / 512);
  // 单独一层，未读点外圈才能挖成透明
  canvas.saveLayer(const Rect.fromLTWH(0, 0, 512, 512), Paint());

  final inset = small ? 0.0 : 20.0;
  final box = RRect.fromRectAndRadius(
    Rect.fromLTRB(inset, inset, 512 - inset, 512 - inset),
    Radius.circular(small ? 116 : 108),
  );
  canvas.drawRRect(
    box,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_top, _bottom],
      ).createShader(box.outerRect),
  );

  final bubble = Path()
    ..addRRect(
      small
          ? RRect.fromLTRBR(84, 108, 428, 352, const Radius.circular(96))
          : RRect.fromLTRBR(108, 132, 404, 346, const Radius.circular(82)),
    );
  final tail = Path();
  if (small) {
    tail
      ..moveTo(126, 290)
      ..quadraticBezierTo(126, 382, 84, 420)
      ..quadraticBezierTo(190, 414, 250, 340)
      ..close();
  } else {
    tail
      ..moveTo(150, 300)
      ..quadraticBezierTo(150, 372, 112, 398)
      ..quadraticBezierTo(190, 398, 236, 340)
      ..close();
  }
  canvas.drawPath(
    Path.combine(PathOperation.union, bubble, tail),
    Paint()..color = Colors.white,
  );

  if (!small) {
    for (final (x, radius) in [(184.0, 25.0), (262.0, 18.0), (328.0, 12.0)]) {
      canvas.drawCircle(Offset(x, 239), radius, Paint()..color = _bottom);
    }
  }

  if (unread) {
    final center = small ? const Offset(382, 130) : const Offset(404, 108);
    final radius = small ? 130.0 : 88.0;
    canvas.drawCircle(
      center,
      radius + (small ? 40 : 24),
      Paint()..blendMode = BlendMode.clear,
    );
    canvas.drawCircle(center, radius, Paint()..color = _red);
  }
  canvas.restore();
  canvas.restore();
}

Future<Uint8List> _png(int px, {required bool unread}) async {
  final recorder = ui.PictureRecorder();
  paintIcon(Canvas(recorder), px.toDouble(), unread: unread);
  final image = await recorder.endRecording().toImage(px, px);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// `.ico`：6 字节文件头，每张图 16 字节的目录项，后面依次是各张 PNG。
Future<Uint8List> _ico({required bool unread}) async {
  final images = [for (final px in _icoSizes) await _png(px, unread: unread)];
  final header = ByteData(6 + 16 * images.length)
    ..setUint16(2, 1, Endian.little) // 1 = 图标
    ..setUint16(4, images.length, Endian.little);
  var offset = header.lengthInBytes;
  for (final (i, image) in images.indexed) {
    final entry = 6 + 16 * i;
    final side = _icoSizes[i] % 256; // 256 写成 0
    header
      ..setUint8(entry, side)
      ..setUint8(entry + 1, side)
      ..setUint16(entry + 4, 1, Endian.little) // 颜色平面数
      ..setUint16(entry + 6, 32, Endian.little) // 每像素位数
      ..setUint32(entry + 8, image.length, Endian.little)
      ..setUint32(entry + 12, offset, Endian.little);
    offset += image.length;
  }
  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    for (final image in images) ...image,
  ]);
}

void main() {
  testWidgets('生成应用图标', (tester) async {
    await tester.runAsync(() async {
      final plain = await _png(256, unread: false);
      final ico = await _ico(unread: false);
      for (final MapEntry(key: path, value: bytes) in {
        'assets/icons/whisper.png': plain,
        'assets/icons/whisper_unread.png': await _png(256, unread: true),
        'assets/icons/app_icon.ico': ico,
        'assets/icons/app_icon_unread.ico': await _ico(unread: true),
        'windows/runner/resources/app_icon.ico': ico,
        'packaging/linux/icons/whisper.png': plain,
      }.entries) {
        File(path).writeAsBytesSync(bytes);
      }
    });
  });
}
