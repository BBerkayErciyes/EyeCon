import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/search_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/search/search_mode_controller.dart';
import 'package:mobile_app/domain/entities/search_target.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeTts tts;
  late ProviderContainer container;

  SearchModeController controller() =>
      container.read(searchModeControllerProvider);

  const bottle = SearchTarget('bottle', 'şişe');

  setUp(() {
    tts = FakeTts();
    container = ProviderContainer(
      overrides: [ttsProvider.overrideWithValue(tts)],
    );
  });

  tearDown(() => container.dispose());

  test('başlangıçta arama kapalıdır', () {
    expect(container.read(searchTargetProvider), isNull);
  });

  test(
    'seçim hedefi ayarlar ve diğer uyarıların kapandığını sesli söyler',
    () async {
      controller().select(bottle);
      await pumpEventQueue();

      expect(container.read(searchTargetProvider), same(bottle));
      expect(tts.spoken, [
        'Arama modu: şişe aranıyor. Diğer engel uyarıları kapalı.',
      ]);
    },
  );

  test(
    'null seçimi aramayı kapatır ve engel uyarılarının döndüğünü söyler',
    () async {
      controller().select(bottle);
      tts.finishCurrent();
      await pumpEventQueue();

      controller().select(null);
      await pumpEventQueue();

      expect(container.read(searchTargetProvider), isNull);
      expect(tts.spoken.last, 'Arama modu kapatıldı. Engel uyarıları açık.');
    },
  );

  test('aynı hedefi tekrar seçmek yeni bildirim üretmez', () async {
    controller().select(bottle);
    controller().select(bottle);
    await pumpEventQueue();

    expect(tts.spoken, hasLength(1));
  });

  test('ortak liste COCO sınıf adları ve Türkçe etiketler içerir', () {
    final names = commonSearchTargets.map((t) => t.className);

    expect(names, containsAll(['person', 'chair', 'bottle', 'cup']));
    expect(commonSearchTargets.every((t) => t.label.isNotEmpty), isTrue);
  });
}
