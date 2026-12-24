// 生成应用图标：两只绿色海螺抱成一个圆，四周透明。
// 每个尺寸都从源图 tool/app_icon_source.png（960×960，不打进应用）缩出来。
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
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _red = Color(0xFFF23B42);

/// `.ico` 里的各个尺寸。每个尺寸单独从源图缩，不从别的尺寸再缩。
const _icoSizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];

/// 源图：正方形，像素是预乘过透明度的 RGBA。
typedef _Source = ({Uint8List pixels, int side});

Future<_Source> _loadSource() async {
  final codec = await ui.instantiateImageCodec(
    File('tool/app_icon_source.png').readAsBytesSync(),
  );
  final image = (await codec.getNextFrame()).image;
  // 默认的 rawRgba 就是预乘过的
  final data = await image.toByteData();
  final source = (pixels: data!.buffer.asUint8List(), side: image.width);
  expect((image.width, image.height), (960, 960));
  image.dispose();
  codec.dispose();
  return source;
}

/// 把源图中间的正方形按面积平均缩到边长 [px]，返回预乘过的 RGBA。
///
/// 引擎自带的缩放一次缩这么多倍会有锯齿或发虚，所以自己算。
Uint8List _shrink(_Source source, int px) {
  // 小图裁得紧一点，图案大一点
  final crop = px <= 24 ? 924 : source.side;
  final start = (source.side - crop) / 2;
  final step = crop / px;

  // 预乘的颜色和透明度，0–255，先不取整
  final average = Float64List(px * px * 4);
  for (var y = 0; y < px; y++) {
    final top = start + y * step, bottom = top + step;
    for (var x = 0; x < px; x++) {
      final left = start + x * step, right = left + step;
      final out = (y * px + x) * 4;
      for (var v = top.floor(); v < math.min(bottom, source.side); v++) {
        final height = math.min(v + 1, bottom) - math.max(v, top);
        for (var u = left.floor(); u < math.min(right, source.side); u++) {
          // 边界上的像素只算盖住的那部分
          final width = math.min(u + 1, right) - math.max(u, left);
          final weight = width * height / (step * step);
          final from = (v * source.side + u) * 4;
          for (var c = 0; c < 4; c++) {
            average[out + c] += weight * source.pixels[from + c];
          }
        }
      }
    }
  }

  final sharpen = px <= 64 ? .5 : 0.0;
  final result = Uint8List(px * px * 4);
  for (var y = 0; y < px; y++) {
    for (var x = 0; x < px; x++) {
      final at = (y * px + x) * 4;
      final alpha = average[at + 3];
      if (alpha <= 0) continue;
      final outAlpha = result[at + 3] = alpha.round();

      // 周围 3×3 的加权和，权重 [1,2,1]×[1,2,1]，图外的不算
      final near = Float64List(4);
      for (var j = math.max(y - 1, 0); j <= math.min(y + 1, px - 1); j++) {
        for (var i = math.max(x - 1, 0); i <= math.min(x + 1, px - 1); i++) {
          final weight = (j == y ? 2 : 1) * (i == x ? 2 : 1);
          for (var c = 0; c < 4; c++) {
            near[c] += weight * average[(j * px + i) * 4 + c];
          }
        }
      }
      for (var c = 0; c < 3; c++) {
        // 锐化算的是没有预乘的颜色，透明度不动；写回去时再预乘
        final color = 255 * average[at + c] / alpha;
        final blur = 255 * near[c] / near[3];
        final sharp = (color + sharpen * (color - blur)).clamp(0, 255);
        result[at + c] = (sharp * outAlpha / 255).round();
      }
    }
  }
  return result;
}

/// 在边长 [px] 的方框里画右上角的未读红点，坐标按 512 算。24 及以下的红点大一些。
void _paintUnread(Canvas canvas, int px) {
  final small = px <= 24;
  canvas.scale(px / 512);
  final center = small ? const Offset(382, 130) : const Offset(404, 108);
  final radius = small ? 130.0 : 88.0;
  canvas.drawCircle(
    center,
    radius + (small ? 40 : 24),
    Paint()..blendMode = BlendMode.clear,
  );
  canvas.drawCircle(center, radius, Paint()..color = _red);
}

Future<Uint8List> _png(_Source source, int px, {required bool unread}) async {
  final decoded = Completer<ui.Image>();
  // rgba8888 要的是预乘过的像素
  ui.decodeImageFromPixels(
    _shrink(source, px),
    px,
    px,
    ui.PixelFormat.rgba8888,
    decoded.complete,
  );
  var image = await decoded.future;
  if (unread) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawImage(image, Offset.zero, Paint());
    _paintUnread(canvas, px);
    final plain = image;
    image = await recorder.endRecording().toImage(px, px);
    plain.dispose();
  }
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// `.ico`：6 字节文件头，每张图 16 字节的目录项，后面依次是各张 PNG。
Future<Uint8List> _ico(_Source source, {required bool unread}) async {
  final images = [
    for (final px in _icoSizes) await _png(source, px, unread: unread),
  ];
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
      final source = await _loadSource();
      final plain = await _png(source, 256, unread: false);
      final ico = await _ico(source, unread: false);
      for (final MapEntry(key: path, value: bytes) in {
        'assets/icons/whisper.png': plain,
        'assets/icons/whisper_unread.png': await _png(
          source,
          256,
          unread: true,
        ),
        'assets/icons/app_icon.ico': ico,
        'assets/icons/app_icon_unread.ico': await _ico(source, unread: true),
        'windows/runner/resources/app_icon.ico': ico,
        'packaging/linux/icons/whisper.png': plain,
      }.entries) {
        File(path).writeAsBytesSync(bytes);
      }
    });
  });
}
