import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app.dart';
import 'package:mobile_app/application/onboarding/onboarding_controller.dart';

import '../support/test_container.dart';

/// Android TalkBack reads labels with the locale the app resolved (Flutter sends
/// it to the engine, which turns it into a LocaleSpan). The app must resolve to
/// Turkish even when the phone is set to another language. Not verified by
/// listening on a phone.
void main() {
  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeTtsOverrides(),
          // Never completes: AppGate stays on its loading screen.
          onboardingDoneProvider.overrideWith(
            (ref) => Completer<bool>().future,
          ),
        ],
        child: const EyeConApp(),
      ),
    );
  }

  testWidgets('MaterialApp declares tr, supports tr and en', (tester) async {
    await pump(tester);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));

    expect(app.locale, const Locale('tr'));
    expect(app.supportedLocales, const [Locale('tr'), Locale('en')]);
    expect(
      app.localizationsDelegates,
      containsAll(GlobalMaterialLocalizations.delegates),
    );
  });

  testWidgets('resolved locale is tr even when the phone language is en_US', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    await pump(tester);

    final context = tester.element(find.byType(Scaffold));

    expect(Localizations.localeOf(context).languageCode, 'tr');
    expect(MaterialLocalizations.of(context).backButtonTooltip, 'Geri');
  });
}
