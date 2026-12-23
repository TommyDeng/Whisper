// AppDatabase 的加密打开：首次建库、旧明文库迁移、密钥丢失、清除全部数据。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whisper/storage/app_database.dart';
import 'package:whisper/storage/db_encryption.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late String path;
  late DbKeyStore keys;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('whisper-open-test');
    path = p.join(dir.path, 'whisper.db');
    keys = DbKeyStore();
  });

  tearDown(() async {
    await AppDatabase.close();
    await dir.delete(recursive: true);
  });

  bool fileContains(String text) =>
      latin1.decode(File(path).readAsBytesSync()).contains(latin1.decode(utf8.encode(text)));

  test('第一次打开：生成密钥，库是加密的，重开数据还在', () async {
    var db = await AppDatabase.openEncrypted(path, keys);
    await db.insert('settings', {'key': 'displayName', 'value': 'whisper-plain-marker'});
    await db.close();

    final key = await keys.load();
    expect(key, isNotNull);
    expect(await DbEncryption.isPlaintextFile(path), isFalse);
    expect(fileContains('whisper-plain-marker'), isFalse);

    db = await AppDatabase.openEncrypted(path, keys);
    expect((await db.query('settings')).single['value'], 'whisper-plain-marker');
    expect(await keys.load(), key, reason: '不会换密钥');
    await db.close();
  });

  test('旧版本的明文库就地加密，数据保留', () async {
    var db = await AppDatabase.openAt(path, singleInstance: false);
    await db.insert('settings', {'key': 'displayName', 'value': 'whisper-plain-marker'});
    await db.close();
    expect(fileContains('whisper-plain-marker'), isTrue);

    db = await AppDatabase.openEncrypted(path, keys);
    expect((await db.query('settings')).single['value'], 'whisper-plain-marker');
    await db.close();
    expect(await DbEncryption.isPlaintextFile(path), isFalse);
    expect(fileContains('whisper-plain-marker'), isFalse);
  });

  test('密钥丢了：旧文件改名留着，另建一个空的新库', () async {
    var db = await AppDatabase.openEncrypted(path, keys);
    await db.insert('settings', {'key': 'displayName', 'value': 'x'});
    await db.close();
    await keys.clear();

    db = await AppDatabase.openEncrypted(path, keys);
    expect(await db.query('settings'), isEmpty);
    await db.close();
    final names = dir.listSync().map((e) => p.basename(e.path)).toList();
    expect(names.where((n) => n.startsWith('whisper.db.unreadable-')), hasLength(1));
  });

  /// 趁库还开着把文件抄一份，相当于异常退出后留下的样子：刚写的还在 -wal 里。
  Future<String> crashCopy() async {
    final db = await AppDatabase.openEncrypted(path, keys);
    await db.insert('settings', {'key': 'displayName', 'value': 'whisper-plain-marker'});
    final copy = p.join(dir.path, 'crashed.db');
    for (final suffix in ['', '-wal']) {
      await File('$path$suffix').copy('$copy$suffix');
    }
    await db.close();
    return copy;
  }

  test('用预写日志，提交仍然落盘；日志里没有明文；异常退出后数据还在', () async {
    var db = await AppDatabase.openEncrypted(path, keys);
    expect((await db.rawQuery('PRAGMA journal_mode')).single.values.single, 'wal');
    expect((await db.rawQuery('PRAGMA synchronous')).single.values.single, 2, reason: 'FULL');
    await db.close();
    expect(File('$path-wal').existsSync(), isFalse, reason: '正常关闭会并回主文件');

    final copy = await crashCopy();
    final wal = latin1.decode(File('$copy-wal').readAsBytesSync());
    expect(wal, isNotEmpty);
    expect(wal.contains('whisper-plain-marker'), isFalse);
    db = await AppDatabase.openEncrypted(copy, keys);
    expect((await db.query('settings')).single['value'], 'whisper-plain-marker');
    await db.close();
  });

  test('密钥丢了：没并回去的日志跟着旧文件一起改名，密钥找回来还能读', () async {
    final copy = await crashCopy();
    final key = (await keys.load())!;
    await keys.clear();
    final fresh = await AppDatabase.openEncrypted(copy, keys);
    expect(await fresh.query('settings'), isEmpty);
    await fresh.close();

    final kept = dir
        .listSync()
        .map((e) => e.path)
        .singleWhere((e) => RegExp(r'crashed\.db\.unreadable-\d+$').hasMatch(e));
    final old = await AppDatabase.openAt(kept, key: key, singleInstance: false);
    expect((await old.query('settings')).single['value'], 'whisper-plain-marker');
    await old.close();
  });

  test('destroyAt 连同日志文件一起删掉', () async {
    final copy = await crashCopy();
    await AppDatabase.destroyAt(copy, keys);
    expect(dir.listSync().where((e) => p.basename(e.path).startsWith('crashed')), isEmpty);
  });

  test('destroyAt 删掉库文件和密钥，之后是一个全新的库', () async {
    final db = await AppDatabase.openEncrypted(path, keys);
    AppDatabase.useForTesting(db);
    await db.insert('settings', {'key': 'displayName', 'value': 'x'});
    final oldKey = await keys.load();

    await AppDatabase.destroyAt(path, keys);
    expect(File(path).existsSync(), isFalse);
    expect(await keys.load(), isNull);

    final fresh = await AppDatabase.openEncrypted(path, keys);
    expect(await fresh.query('settings'), isEmpty);
    expect(await keys.load(), isNot(oldKey));
    await fresh.close();
  });
}
