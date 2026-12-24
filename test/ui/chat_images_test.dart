import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/ui/chat_images.dart';
import 'package:whisper/ui/clipboard_image.dart';
import 'package:whisper/ui/about.dart';

void main() {
  group('图片文件名', () {
    test('按扩展名识别常见图片，忽略大小写', () {
      expect(isImageFileName('photo.PNG'), isTrue);
      expect(isImageFileName('a.jpg'), isTrue);
      expect(isImageFileName('a.jpeg'), isTrue);
      expect(isImageFileName('a.gif'), isTrue);
      expect(isImageFileName('a.webp'), isTrue);
      expect(isImageFileName('a.bmp'), isTrue);
      expect(isImageFileName('notes.txt'), isFalse);
      expect(isImageFileName('noext'), isFalse);
      expect(isImageFileName('a.'), isFalse);
    });

    test('剪贴板格式落到扩展名', () {
      expect(clipboardImageExtension('image/png'), 'png');
      expect(clipboardImageExtension('jpeg'), 'jpg');
      expect(clipboardImageExtension('image/gif'), 'gif');
      expect(clipboardImageExtension('unknown'), 'png');
    });
  });

  group('转成 PNG', () {
    // 1x1 的 GIF 和 PNG
    final gif = base64Decode(
      'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
    );
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
      'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
    );

    test('识别 PNG 文件头', () {
      expect(isPngBytes(png), isTrue);
      expect(isPngBytes(gif), isFalse);
      expect(isPngBytes(const [0x89, 0x50]), isFalse);
    });

    testWidgets('PNG 原样返回，其它格式重新编码成 PNG', (tester) async {
      await tester.runAsync(() async {
        expect(await imageBytesAsPng(png), same(png));
        final converted = await imageBytesAsPng(gif);
        expect(isPngBytes(converted), isTrue);
      });
    });

    testWidgets('不是图片时抛异常', (tester) async {
      await tester.runAsync(() async {
        await expectLater(
          imageBytesAsPng(Uint8List.fromList([1, 2, 3, 4])),
          throwsA(anything),
        );
      });
    });
  });

  group('剪贴板图片落盘', () {
    test('按格式写临时文件', () async {
      final dir = await Directory.systemTemp.createTemp('whisper-paste-test');
      addTearDown(() => dir.delete(recursive: true));
      final file = await writeClipboardImageToTemp(
        image: ClipboardImageBytes(
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          format: 'image/jpeg',
        ),
        directory: dir,
        now: DateTime.utc(2026, 11, 12, 13, 14, 15),
      );
      expect(file.path.endsWith('.jpg'), isTrue);
      expect(await file.readAsBytes(), [1, 2, 3, 4]);
    });
  });

  group('粘贴的先后', () {
    final image = ClipboardImageBytes(
      bytes: Uint8List.fromList([1]),
      format: 'png',
    );

    test('文件排在最前', () async {
      final got = await readPaste(
        _FakePaste(paths: ['/a.txt', '/b.txt'], string: 'a', picture: image),
      );
      expect((got as PastedFiles).paths, ['/a.txt', '/b.txt']);
    });

    test('Excel 同时带文字和图片：按文字', () async {
      final got = await readPaste(
        _FakePaste(string: '1\t2\r\n3\t4\r\n', picture: image),
      );
      expect((got as PastedText).text, '1\t2\n3\t4\n');
    });

    test('只有图片才当图片；读文件出错不影响后面；什么都没有是 null', () async {
      expect(
        await readPaste(_FakePaste(picture: image, filesFail: true)),
        isA<PastedImage>(),
      );
      expect(await readPaste(_FakePaste(string: '')), isNull);
    });
  });

  group('关于版本文案', () {
    test('拼出版本号和构建号', () {
      expect(formatAppVersion('1.0.3', '4'), '1.0.3（4）');
      expect(formatAppVersion('1.0.3', ''), '1.0.3');
      expect(formatAppVersion('', ''), '未知版本');
    });
  });
}

class _FakePaste extends PasteSource {
  const _FakePaste({
    this.paths = const [],
    this.string,
    this.picture,
    this.filesFail = false,
  });

  final List<String> paths;
  final String? string;
  final ClipboardImageBytes? picture;
  final bool filesFail;

  @override
  Future<List<String>> files() async =>
      filesFail ? throw StateError('读不出来') : paths;

  @override
  Future<String?> text() async => string;

  @override
  Future<ClipboardImageBytes?> image() async => picture;
}
