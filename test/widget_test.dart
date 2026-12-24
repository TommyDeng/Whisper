import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/ui/main_app.dart';

void main() {
  testWidgets('shows whisper app shell', (tester) async {
    await tester.pumpWidget(
      WhisperApp(appearance: ValueNotifier(ThemeMode.system)),
    );

    expect(find.text('耳语'), findsOneWidget);
  });
}
