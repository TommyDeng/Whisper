import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// 图标由 tool/generate_app_icons.dart 生成；这里查生成的文件是完整的。
void main() {
  Future<ui.Image> decode(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    return (await codec.getNextFrame()).image;
  }

  Future<int> alphaAt(ui.Image image, double x, double y) async {
    final data = await image.toByteData();
    final px = (y * image.height).floor() * image.width;
    return data!.getUint8((px + (x * image.width).floor()) * 4 + 3);
  }

  /// 普通图标四个角透明，正中不透明。16 px 的海螺尖会扫到角上的像素，
  /// 留一点点（不到 16/255）看不出来。
  Future<void> expectPlain(ui.Image image, String reason) async {
    for (final (x, y) in [(0.0, 0.0), (.999, 0.0), (0.0, .999), (.999, .999)]) {
      final alpha = await alphaAt(image, x, y);
      expect(alpha, lessThan(16), reason: '$reason 角 ($x, $y)');
    }
    expect(await alphaAt(image, .5, .5), 255, reason: '$reason 正中');
  }

  for (final path in [
    'assets/icons/app_icon.ico',
    'assets/icons/app_icon_unread.ico',
    'windows/runner/resources/app_icon.ico',
  ]) {
    testWidgets('$path 里各个尺寸都解得出来', (tester) async {
      await tester.runAsync(() async {
        final bytes = File(path).readAsBytesSync();
        final data = ByteData.sublistView(bytes);
        expect(data.getUint16(0, Endian.little), 0);
        expect(data.getUint16(2, Endian.little), 1);
        final sizes = <int>[];
        for (var i = 0; i < data.getUint16(4, Endian.little); i++) {
          final entry = 6 + 16 * i;
          final side = data.getUint8(entry) == 0 ? 256 : data.getUint8(entry);
          final length = data.getUint32(entry + 8, Endian.little);
          final offset = data.getUint32(entry + 12, Endian.little);
          final image = await decode(
            Uint8List.sublistView(bytes, offset, offset + length),
          );
          expect((image.width, image.height), (side, side));
          // 角上透明，图案偏左下的地方（离未读红点远）不透明
          expect(await alphaAt(image, 0, 0), lessThan(128));
          expect(await alphaAt(image, .3, .6), 255);
          if (!path.contains('unread')) await expectPlain(image, '$path $side');
          sizes.add(side);
        }
        expect(sizes, [16, 20, 24, 32, 40, 48, 64, 128, 256]);
      });
    });
  }

  testWidgets('PNG 图标是 256 见方', (tester) async {
    await tester.runAsync(() async {
      for (final path in [
        'assets/icons/whisper.png',
        'assets/icons/whisper_unread.png',
        'packaging/linux/icons/whisper.png',
      ]) {
        final image = await decode(File(path).readAsBytesSync());
        expect((image.width, image.height), (256, 256), reason: path);
        if (!path.contains('unread')) await expectPlain(image, path);
      }
    });
  });
}
