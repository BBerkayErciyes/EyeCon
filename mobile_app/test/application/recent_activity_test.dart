import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/activity/recent_activity_controller.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/services/activity_text.dart';
import 'package:mobile_app/presentation/widgets/activity_cards.dart';

import '../fakes/fakes.dart';

EventLogEntry entry(
  EventType type, [
  Map<String, Object?> payload = const {},
]) =>
    EventLogEntry(at: DateTime(2026, 1, 1, 9, 5), type: type, payload: payload);

void main() {
  group('describeEvent', () {
    test('Türkçe kısa metinler', () {
      expect(describeEvent(entry(EventType.connect)), 'Gözlük bağlandı');
      expect(
        describeEvent(entry(EventType.disconnect)),
        'Gözlük bağlantısı koptu',
      );
      expect(
        describeEvent(entry(EventType.handshakeFail)),
        'Uyumsuz gözlük yazılımı',
      );
      expect(
        describeEvent(
          entry(EventType.modeChange, {'effective': 'saver', 'user': 'full'}),
        ),
        'Mod: tasarruf',
      );
      expect(
        describeEvent(entry(EventType.button, {'gesture': 'double'})),
        'Düğme: çift basış',
      );
      expect(
        describeEvent(entry(EventType.sos, {'outcome': 'callPlaced'})),
        'SOS: arama başlatıldı',
      );
      expect(
        describeEvent(entry(EventType.sos, {'outcome': 'failed'})),
        'SOS: arama yapılamadı',
      );
      expect(
        describeEvent(
          entry(EventType.battery, {'percent': 14, 'level': 'low'}),
        ),
        'Pil düşük: %14',
      );
      expect(
        describeEvent(
          entry(EventType.battery, {'percent': 4, 'level': 'critical'}),
        ),
        'Pil kritik: %4',
      );
      expect(
        describeEvent(
          entry(EventType.obstacle, {'direction': 'left', 'class': 'sandalye'}),
        ),
        'Engel: solda sandalye',
      );
      expect(
        describeEvent(entry(EventType.obstacle, {'direction': 'center'})),
        'Engel: önde',
      );
      expect(describeEvent(entry(EventType.barcode)), 'Barkod okundu');
    });

    test('her olay türü için metin vardır', () {
      for (final type in EventType.values) {
        expect(describeEvent(entry(type)), isNotEmpty);
      }
    });

    test('saat biçimi', () {
      expect(clockText(DateTime(2026, 1, 1, 9, 5)), '09:05');
    });
  });

  group('RecentActivityController', () {
    late InMemoryEventLogRepository log;
    late InMemoryRecognitionRepository recognitions;
    late ProviderContainer container;
    var containerMade = false;

    ActivityState state() => container.read(recentActivityControllerProvider);

    ProviderContainer make() {
      containerMade = true;
      return ProviderContainer(
        overrides: [
          eventLogRepositoryProvider.overrideWithValue(log),
          recognitionRepositoryProvider.overrideWithValue(recognitions),
        ],
      );
    }

    setUp(() {
      log = InMemoryEventLogRepository();
      recognitions = InMemoryRecognitionRepository();
      containerMade = false;
    });

    // The widget test below never builds `container`; a late variable that was
    // not assigned in this test must not be touched (order-dependent failure).
    tearDown(() {
      if (containerMade) container.dispose();
    });

    test('açılışta depodaki son 5 olayı ve son sonucu yükler', () async {
      for (var i = 0; i < 7; i++) {
        await log.add(
          EventLogEntry(at: DateTime(2026, 1, 1, 9, i), type: EventType.button),
        );
      }
      await recognitions.add(
        RecognitionRecord(
          at: DateTime(2026, 1, 1),
          kind: RecognitionKind.text,
          trigger: RecognitionTrigger.ui,
          summary: 'eski',
        ),
      );

      container = make();
      container.read(recentActivityControllerProvider);
      await pumpEventQueue();

      expect(state().events, hasLength(5));
      expect(state().lastResult?.summary, 'eski');
    });

    test('yeni olay ve sonuç canlı yansır; liste 5 ile sınırlıdır', () async {
      container = make();
      container.read(recentActivityControllerProvider);
      await pumpEventQueue();

      final logger = container.read(eventLoggerProvider);

      for (var i = 0; i < 6; i++) {
        logger.log(EventType.button, payload: {'gesture': 'single', 'n': i});
        await pumpEventQueue();
      }

      expect(state().events, hasLength(5));
      expect(state().events.first.payload['n'], 5, reason: 'en yeni önce');

      await container
          .read(recognitionFeedProvider)
          .add(
            RecognitionRecord(
              at: DateTime(2026, 1, 1, 10),
              kind: RecognitionKind.barcode,
              trigger: RecognitionTrigger.buttonDouble,
              summary: 'Barkod: 1 2 3',
            ),
          );
      await pumpEventQueue();

      expect(state().lastResult?.kind, RecognitionKind.barcode);
    });

    testWidgets(
      'kartlar: boşken "Henüz etkinlik yok", sonuç varken özet ve Tekrar oku',
      (tester) async {
        final tts = FakeTts();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              eventLogRepositoryProvider.overrideWithValue(
                InMemoryEventLogRepository(),
              ),
              recognitionRepositoryProvider.overrideWithValue(
                InMemoryRecognitionRepository(),
              ),
              ttsProvider.overrideWithValue(tts),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [LastResultCard(), RecentActivityCard()],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Henüz etkinlik yok.'), findsOneWidget);
        expect(find.text('Tekrar oku'), findsNothing);

        final scope = ProviderScope.containerOf(
          tester.element(find.byType(LastResultCard)),
        );

        scope.read(eventLoggerProvider).log(EventType.connect);
        await scope
            .read(recognitionFeedProvider)
            .add(
              RecognitionRecord(
                at: DateTime(2026, 1, 1, 14, 30),
                kind: RecognitionKind.text,
                trigger: RecognitionTrigger.ui,
                summary: 'Çıkış',
              ),
            );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Son sonuç · Metin · 14:30'),
          findsOneWidget,
        );
        expect(find.text('Çıkış'), findsOneWidget);
        expect(find.textContaining('Gözlük bağlandı'), findsOneWidget);

        await tester.tap(find.text('Tekrar oku'));
        await tester.pump();

        expect(tts.spoken, ['Çıkış']);
      },
    );
  });
}
