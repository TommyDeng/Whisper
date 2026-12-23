import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/app_services.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/contacts_list.dart';

void main() {
  testWidgets('读不到身份密钥时，边栏顶部有提示', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ContactsListScreen(
          loadContacts: () async => [],
          loadUnread: () async => {},
          isOnline: (_) => false,
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('读不到本机的身份密钥'), findsNothing);

    // 测试环境没有系统安全存储，读身份必然失败
    await tester.runAsync(
      () => expectLater(
        AppServices.instance.identityManager.identity,
        throwsA(anything),
      ),
    );
    await tester.pump();
    expect(find.textContaining('读不到本机的身份密钥'), findsOneWidget);
  });
}
