import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app.dart';

import '../support/test_container.dart';

void main() {
  testWidgets('MaterialApp title is "EyeCon"', (tester) async {
    await tester.pumpWidget(
      ProviderScope(overrides: fakeTtsOverrides(), child: const EyeConApp()),
    );

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'EyeCon',
    );
  });
}
