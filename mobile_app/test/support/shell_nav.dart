import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';

/// Selects a bottom-bar tab of [AppShell] (phone/mock) by its label.
Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(ShellBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}
