import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/presentation/widgets/settings_parts.dart';
import 'package:mobile_app/presentation/pages/settings/contact_page.dart';

import '../fakes/fakes.dart';

/// The "Kişi kaydedilsin mi?" confirmation: the safe choice (Vazgeç) has the
/// initial focus, the title names the dialog route, nothing is announced twice.
void main() {
  late InMemorySettingsRepository repository;
  late FakeEmergencyCall call;

  setUp(() {
    repository = InMemorySettingsRepository();
    call = FakeEmergencyCall();
  });

  Future<void> openDialog(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          ttsProvider.overrideWithValue(FakeTts()),
          emergencyCallPortProvider.overrideWithValue(call),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: ContactPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(SettingsField, 'Kişi adı'),
      'Ayşe',
    );
    await tester.enterText(
      find.widgetWithText(SettingsField, 'Telefon numarası'),
      '+90 555 111 22 33',
    );
    await tester.tap(find.text('Kaydet ve onayla'));
    await tester.pumpAndSettle();
  }

  testWidgets('(a) Vazgeç holds the initial focus when the dialog opens', (
    tester,
  ) async {
    await openDialog(tester);

    expect(find.text('Kişi kaydedilsin mi?'), findsOneWidget);

    final cancel = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Vazgeç'),
    );

    expect(cancel.autofocus, isTrue);
    expect(
      Focus.of(tester.element(find.text('Vazgeç'))).hasPrimaryFocus,
      isTrue,
      reason: 'the focus is on Vazgeç, not on the confirm button',
    );
    expect(
      Focus.of(tester.element(find.text('Evet, kaydet'))).hasPrimaryFocus,
      isFalse,
    );
  });

  testWidgets('(b) pressing Vazgeç returns without saving', (tester) async {
    await openDialog(tester);

    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();

    expect(find.text('Kişi kaydedilsin mi?'), findsNothing);
    expect((await repository.load()).emergencyNumber, isEmpty);
    expect(call.prepareCount, 0);
  });

  testWidgets('(b2) activating the focused button (keyboard Enter) cancels', (
    tester,
  ) async {
    await openDialog(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Kişi kaydedilsin mi?'), findsNothing);
    expect((await repository.load()).emergencyNumber, isEmpty);
  });

  testWidgets('(c) the confirm button still saves when tapped explicitly', (
    tester,
  ) async {
    await openDialog(tester);

    await tester.tap(find.text('Evet, kaydet'));
    await tester.pumpAndSettle();

    final stored = await repository.load();

    expect(stored.hasVerifiedContact, isTrue);
    expect(stored.emergencyNumber, '+905551112233');
    expect(call.prepareCount, 1);
  });

  testWidgets('(d) title and question semantics are present exactly once', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await openDialog(tester);

    // The title and the question are each ONE visible text.
    expect(find.text('Kişi kaydedilsin mi?'), findsOneWidget);
    expect(find.textContaining('olarak kaydedilecek'), findsOneWidget);

    // The dialog route is named by the title (announced on open): one node.
    final routeNames = find.semantics.byPredicate((n) {
      final data = n.getSemanticsData();

      return data.flagsCollection.namesRoute &&
          data.label == 'Kişi kaydedilsin mi?';
    });

    expect(routeNames, findsOneWidget);

    // Question: a single semantics node carries it.
    final question = find.semantics.byPredicate(
      (n) => n.getSemanticsData().label.contains('olarak kaydedilecek'),
    );

    expect(question, findsOneWidget);

    // Both buttons are labelled once, in the unchanged order (Vazgeç first).
    final labels = <String>[];

    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();

      if (data.hasAction(SemanticsAction.tap) &&
          (data.label == 'Vazgeç' || data.label == 'Evet, kaydet')) {
        labels.add(data.label);
      }
      node.visitChildren((child) {
        visit(child);

        return true;
      });
    }

    // ignore: deprecated_member_use
    visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);

    expect(labels, ['Vazgeç', 'Evet, kaydet']);

    handle.dispose();
  });

  testWidgets('focus returns to the opener after the dialog closes', (
    tester,
  ) async {
    await openDialog(tester);

    // Focus the opener before it is tapped again.
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();

    final opener = Focus.of(tester.element(find.text('Kaydet ve onayla')));

    opener.requestFocus();
    await tester.pump();
    await tester.tap(find.text('Kaydet ve onayla'));
    await tester.pumpAndSettle();
    expect(find.text('Kişi kaydedilsin mi?'), findsOneWidget);

    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus, opener);
  });
}
