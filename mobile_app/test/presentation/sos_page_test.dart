import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/presentation/pages/sos_page.dart';

import '../support/semantics_stops.dart';

void main() {
  late StreamController<SosStatus> statuses;

  setUp(() => statuses = StreamController<SosStatus>.broadcast());
  tearDown(() => statuses.close());

  Future<void> pump(WidgetTester tester, {SosStatus? first}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sosStatusProvider.overrideWith((ref) => statuses.stream)],
        child: const MaterialApp(home: SosPage()),
      ),
    );

    if (first != null) {
      statuses.add(first);
      await tester.pump();
      await tester.pump();
    }
  }

  testWidgets('no data yet: title and circle only, no invented lines', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('SOS etkin'), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);
    expect(find.textContaining('arama ekranında sürer'), findsNothing);
  });

  testWidgets('calling: headline, source, verified contact', (tester) async {
    await pump(
      tester,
      first: const SosStatus(
        phase: SosPhase.calling,
        episode: 1,
        contactName: 'Ayşe',
      ),
    );

    expect(find.text('aranıyor…'), findsOneWidget);
    expect(find.text('Gözlükten başlatıldı'), findsOneWidget);
    expect(find.text('Acil kişi: Ayşe (onaylandı)'), findsOneWidget);
    expect(find.textContaining('Hoparlör'), findsNothing, reason: 'no data');
  });

  testWidgets('no verified contact: failure text, no contact line', (
    tester,
  ) async {
    await pump(
      tester,
      first: const SosStatus(
        phase: SosPhase.failed,
        episode: 1,
        failure: SosFailure.noContact,
      ),
    );

    expect(find.text('Başarısız: onaylanmış acil kişi yok'), findsOneWidget);
    expect(find.textContaining('Acil kişi:'), findsNothing);
  });

  testWidgets('placed: approximate counter starts', (tester) async {
    await pump(
      tester,
      first: const SosStatus(phase: SosPhase.placed, episode: 1),
    );

    expect(find.text('Yaklaşık 0:00'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));

    expect(find.text('Yaklaşık 0:03'), findsOneWidget);
    expect(
      find.text('Görüşme telefonun arama ekranında sürer'),
      findsOneWidget,
    );
  });

  testWidgets('no cancel control, no animation, few screen reader stops', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pump(
      tester,
      first: const SosStatus(phase: SosPhase.calling, episode: 1),
    );

    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(TextButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    // Settles at once: nothing animates.
    await tester.pumpAndSettle();
    expect(screenReaderStops(tester).length, lessThanOrEqualTo(10));

    handle.dispose();
  });
}
