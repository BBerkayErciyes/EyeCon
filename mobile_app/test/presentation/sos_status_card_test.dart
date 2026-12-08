import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/sos/sos_controller.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/widgets/sos_status_card.dart';

import '../fakes/fakes.dart';

const _calling = SosStatus(
  phase: SosPhase.calling,
  episode: 1,
  contactName: 'Ayşe',
);
const _placed = SosStatus(
  phase: SosPhase.placed,
  episode: 1,
  contactName: 'Ayşe',
);

void main() {
  group('describeSosStatus', () {
    test('durum metinleri', () {
      String text(SosStatus s) => describeSosStatus(s).status;

      expect(text(const SosStatus(phase: SosPhase.received)), 'SOS alındı');
      expect(text(_calling), 'Aranıyor');
      expect(text(_placed), 'Arandı');
      expect(
        text(const SosStatus(phase: SosPhase.awaitingUser)),
        'Onay bekleniyor (iOS)',
      );
      expect(
        text(
          const SosStatus(
            phase: SosPhase.failed,
            failure: SosFailure.noContact,
          ),
        ),
        'Başarısız: onaylanmış acil kişi yok',
      );
      expect(
        text(
          const SosStatus(
            phase: SosPhase.failed,
            failure: SosFailure.callFailed,
          ),
        ),
        'Başarısız: arama yapılamadı',
      );
      expect(
        text(
          const SosStatus(
            phase: SosPhase.failed,
            failure: SosFailure.noCallPermission,
          ),
        ),
        'Başarısız: arama izni yok',
      );
      expect(
        text(const SosStatus(phase: SosPhase.placed, dryRun: true)),
        'Deneme modu: arama yapılmadı',
      );
    });

    test('acil kişi "onaylandı" (asla "doğrulandı"); kişi yoksa satır yok', () {
      expect(
        describeSosStatus(_calling).contact,
        'Acil kişi: Ayşe (onaylandı)',
      );
      expect(
        describeSosStatus(const SosStatus(phase: SosPhase.placed)).contact,
        'Acil kişi: acil durum kişisi (onaylandı)',
      );
      expect(
        describeSosStatus(
          const SosStatus(
            phase: SosPhase.failed,
            failure: SosFailure.noContact,
          ),
        ).contact,
        isNull,
      );
      expect(
        describeSosStatus(
          const SosStatus(phase: SosPhase.received, contactName: 'Ayşe'),
        ).contact,
        isNull,
      );
      expect(
        describeSosStatus(
          const SosStatus(
            phase: SosPhase.placed,
            contactName: 'Ayşe',
            dryRun: true,
          ),
        ).contact,
        isNull,
        reason: 'deneme modunda kişi denetlenmez',
      );

      for (final phase in SosPhase.values) {
        final d = describeSosStatus(
          SosStatus(phase: phase, contactName: 'Ayşe'),
        );

        expect('${d.status} ${d.contact}', isNot(contains('doğrula')));
      }
    });

    test('sayaç "yaklaşık" ve dakika:saniye', () {
      expect(describeSosStatus(_placed).counter, isNull);
      expect(
        describeSosStatus(
          _placed,
          elapsed: const Duration(seconds: 12),
        ).counter,
        'Yaklaşık 0:12',
      );
      expect(
        describeSosStatus(
          _placed,
          elapsed: const Duration(seconds: 65),
        ).counter,
        'Yaklaşık 1:05',
      );
    });
  });

  group('SosStatusCard', () {
    late StreamController<SosStatus> statuses;

    setUp(() => statuses = StreamController<SosStatus>.broadcast());
    tearDown(() => statuses.close());

    Future<void> pumpCard(
      WidgetTester tester, {
      Duration linger = SosStatusCard.defaultLinger,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sosStatusProvider.overrideWith((ref) => statuses.stream)],
          child: MaterialApp(
            home: Scaffold(
              body: ListView(children: [SosStatusCard(lingerFor: linger)]),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    /// The stream event arrives as a microtask; the card rebuilds on the
    /// following frame.
    Future<void> emit(WidgetTester tester, SosStatus status) async {
      statuses.add(status);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('SOS yokken görünmez', (tester) async {
      await pumpCard(tester);

      expect(find.text('SOS'), findsNothing);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('aranıyor: başlık, durum, kişi; sayaç yok', (tester) async {
      await pumpCard(tester);
      await emit(tester, _calling);

      expect(find.text('SOS'), findsOneWidget);
      expect(find.text('Aranıyor'), findsOneWidget);
      expect(find.text('Acil kişi: Ayşe (onaylandı)'), findsOneWidget);
      expect(find.textContaining('Yaklaşık'), findsNothing);
    });

    testWidgets('arandı: sayaç arama anından saniye saniye (fake timer)', (
      tester,
    ) async {
      await pumpCard(tester, linger: const Duration(minutes: 5));
      await emit(tester, _calling);
      await tester.pump(const Duration(seconds: 3));
      await emit(tester, _placed);

      expect(find.text('Arandı'), findsOneWidget);
      expect(find.text('Yaklaşık 0:00'), findsOneWidget);

      await tester.pump(const Duration(seconds: 12));

      expect(find.text('Yaklaşık 0:12'), findsOneWidget);
    });

    testWidgets('sonuçlandıktan sonra 60 sn kalır ve kalkar', (tester) async {
      await pumpCard(tester);
      await emit(tester, _placed);

      await tester.pump(const Duration(seconds: 59));
      expect(find.text('SOS'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('SOS'), findsNothing);
    });

    testWidgets('sayaç 1:00 değerinde durur', (tester) async {
      await pumpCard(tester, linger: const Duration(minutes: 5));
      await emit(tester, _placed);

      await tester.pump(const Duration(seconds: 59));
      expect(find.text('Yaklaşık 0:59'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Yaklaşık 1:00'), findsOneWidget);

      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Yaklaşık 1:00'), findsOneWidget);
    });

    testWidgets('başarısız (kişi yok) da görünür ve kalkar; sayaç yok', (
      tester,
    ) async {
      await pumpCard(tester);
      await emit(
        tester,
        const SosStatus(
          phase: SosPhase.failed,
          episode: 1,
          failure: SosFailure.noContact,
        ),
      );

      expect(find.text('Başarısız: onaylanmış acil kişi yok'), findsOneWidget);
      expect(find.textContaining('Acil kişi:'), findsNothing);
      expect(find.textContaining('Yaklaşık'), findsNothing);

      await tester.pump(SosStatusCard.defaultLinger);
      expect(find.text('SOS'), findsNothing);
    });

    testWidgets('yeni SOS bekleme süresini ve sayacı sıfırlar', (tester) async {
      await pumpCard(tester);
      await emit(tester, _placed);
      await tester.pump(const Duration(seconds: 8));

      await emit(tester, _calling.copyWithEpisode(2));
      await tester.pump(const Duration(seconds: 30));

      expect(find.text('Aranıyor'), findsOneWidget, reason: 'sürüyor, kalkmaz');

      await emit(tester, _placed.copyWithEpisode(2));
      expect(find.text('Yaklaşık 0:00'), findsOneWidget);
    });

    testWidgets('tek anlam grubu, canlı bölge değil', (tester) async {
      final handle = tester.ensureSemantics();

      await pumpCard(tester, linger: const Duration(minutes: 5));
      await emit(tester, _placed);
      await tester.pump(const Duration(seconds: 12));

      final card = find.semantics.byPredicate(
        (n) => n.label.startsWith('SOS.'),
      );

      expect(card, findsOne);

      final data = card.evaluate().single.getSemanticsData();

      expect(
        data.label,
        'SOS. Arandı. Acil kişi: Ayşe (onaylandı). Yaklaşık 0:12',
      );
      expect(data.flagsCollection.isLiveRegion, isFalse);
      expect(find.bySemanticsLabel('Arandı'), findsNothing, reason: 'tek grup');

      handle.dispose();
    });
  });

  group('ana ekranda', () {
    late StreamController<SosStatus> statuses;

    setUp(() => statuses = StreamController<SosStatus>.broadcast());
    tearDown(() => statuses.close());

    Future<void> pumpHome(
      WidgetTester tester, {
      double textScale = 1.0,
      Size size = const Size(360, 3000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
            ttsProvider.overrideWithValue(FakeTts()),
            hapticProvider.overrideWithValue(FakeHaptic()),
            frameSourceProvider.overrideWithValue(FakeFrameSource()),
            distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
            objectDetectorProvider.overrideWithValue(FakeDetector()),
            deviceConnectionProvider.overrideWithValue(FakeConnection()),
            signalSourceProvider.overrideWithValue(FakeSignalSource()),
            textReaderProvider.overrideWithValue(FakeTextReader()),
            metricsLogProvider.overrideWithValue((_) {}),
            sosStatusProvider.overrideWith((ref) => statuses.stream),
          ],
          child: const MaterialApp(home: HomePage()),
        ),
      );
      await tester.pump();
    }

    testWidgets('SOS yokken kart yok', (tester) async {
      await pumpHome(tester);

      expect(find.text('SOS'), findsNothing);
    });

    testWidgets('SOS varken en üstte, durum kartının üstünde', (tester) async {
      await pumpHome(tester);
      statuses.add(_calling);
      await tester.pump();
      await tester.pump();

      expect(find.text('SOS'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('SOS')).dy,
        lessThan(tester.getTopLeft(find.text('Hazır değil')).dy),
      );
    });

    testWidgets('yatay yerleşimde de en üstte', (tester) async {
      await pumpHome(tester, size: const Size(900, 600));
      statuses.add(_calling);
      await tester.pump();
      await tester.pump();

      expect(
        tester.getTopLeft(find.text('SOS')).dy,
        lessThan(tester.getTopLeft(find.text('Hazır değil')).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('2.0x metin ölçeğinde taşma yok (en uzun metinler)', (
      tester,
    ) async {
      await pumpHome(tester, textScale: 2.0);

      for (final status in [
        const SosStatus(
          phase: SosPhase.failed,
          episode: 1,
          failure: SosFailure.noContact,
        ),
        const SosStatus(
          phase: SosPhase.placed,
          episode: 2,
          contactName: 'Ayşe Nur Yılmaz-Karaosmanoğlu',
        ),
        const SosStatus(phase: SosPhase.placed, episode: 3, dryRun: true),
      ]) {
        statuses.add(status);
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull, reason: status.phase.name);
      }
    });
  });
}

extension on SosStatus {
  SosStatus copyWithEpisode(int episode) => SosStatus(
    phase: phase,
    episode: episode,
    failure: failure,
    contactName: contactName,
    dryRun: dryRun,
  );
}
