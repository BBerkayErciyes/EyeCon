import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/text/text_reading_controller.dart';
import 'package:mobile_app/presentation/pages/text_barcode_page.dart';

class _Spy extends TextReadingController {
  static int cancels = 0;

  @override
  void cancelScan() => cancels++;
}

void main() {
  setUp(() => _Spy.cancels = 0);

  testWidgets('leaving the screen cancels a running scan, once', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [textReadingControllerProvider.overrideWith(_Spy.new)],
        child: const MaterialApp(home: Scaffold(body: ScanLeaveGuard())),
      ),
    );

    expect(_Spy.cancels, 0);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [textReadingControllerProvider.overrideWith(_Spy.new)],
        child: const MaterialApp(home: Scaffold(body: SizedBox())),
      ),
    );

    expect(_Spy.cancels, 1);
  });

  testWidgets('the guard draws nothing and adds no semantics', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [textReadingControllerProvider.overrideWith(_Spy.new)],
        child: const MaterialApp(home: Scaffold(body: ScanLeaveGuard())),
      ),
    );

    expect(tester.getSize(find.byType(ScanLeaveGuard)), Size.zero);
    expect(_Spy.cancels, 0);
    handle.dispose();
  });
}
