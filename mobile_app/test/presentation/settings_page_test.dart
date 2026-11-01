import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';

void main() {
  late InMemorySettingsRepository repository;
  late FakeTts tts;
  late FakeEmergencyCall call;

  setUp(() {
    repository = InMemorySettingsRepository();
    tts = FakeTts();
    call = FakeEmergencyCall();
  });

  Future<void> pumpSettings(WidgetTester tester, {Widget? home}) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          ttsProvider.overrideWithValue(tts),
          emergencyCallPortProvider.overrideWithValue(call),
        ],
        child: MaterialApp(home: home ?? const SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('kayıtlı değerler ve doğrulanmış kişi gösterilir', (tester) async {
    await repository.save(
      UserSettings(
        ttsRate: 0.8,
        hapticIntensity: 60,
        emergencyName: 'Ayşe',
        emergencyNumber: '+905551112233',
        emergencyVerifiedAt: DateTime(2026, 1, 1),
      ),
    );

    await pumpSettings(tester);

    expect(find.text('Konuşma hızı: %80'), findsOneWidget);
    expect(find.text('Titreşim şiddeti: %60'), findsOneWidget);
    expect(find.text('Doğrulandı: Ayşe, +905551112233'), findsOneWidget);
    expect(find.text('Ayşe'), findsOneWidget);
  });

  testWidgets('tüm denetimlerin ekran okuyucu etiketi vardır', (tester) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester);

    expect(find.bySemanticsLabel(RegExp('^Konuşma hızı')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Ses düzeyi')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Titreşim şiddeti')), findsOneWidget);
    expect(find.bySemanticsLabel('Kişi adı'), findsOneWidget);
    expect(find.bySemanticsLabel('Telefon numarası'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('^Acil durum kişisini kaydet ve doğrula')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Ses ve titreşim'), findsOneWidget);
    expect(find.bySemanticsLabel('Acil durum kişisi'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('kaydırıcı bırakılınca değer kaydedilir ve TTS\'e uygulanır',
      (tester) async {
    await pumpSettings(tester);

    await tester.drag(find.byType(Slider).first, const Offset(-300, 0));
    await tester.pumpAndSettle();

    final stored = await repository.load();

    expect(stored.ttsRate, lessThan(0.65));
    expect(tts.configured.last.$1, stored.ttsRate);
  });

  testWidgets('"Örnek konuş" örnek cümleyi okutur', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('Örnek konuş'));
    await tester.pump();

    expect(tts.spoken.single, contains('örneğidir'));
  });

  group('acil durum kişisi', () {
    testWidgets('geçersiz numara hata gösterir ve kaydedilmez', (tester) async {
      await pumpSettings(tester);

      await tester.enterText(find.widgetWithText(TextField, 'Telefon numarası'), 'abc');
      await tester.tap(find.text('Kaydet ve doğrula'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Evet, kaydet'));
      await tester.pumpAndSettle();

      expect(find.text('Geçerli bir telefon numarası girin.'), findsOneWidget);
      expect((await repository.load()).emergencyNumber, isEmpty);
    });

    testWidgets('onaylanırsa kaydedilir, doğrulanır, izin istenir',
        (tester) async {
      await pumpSettings(tester);

      await tester.enterText(find.widgetWithText(TextField, 'Kişi adı'), 'Ayşe');
      await tester.enterText(
        find.widgetWithText(TextField, 'Telefon numarası'),
        '+90 555 111 22 33',
      );
      await tester.tap(find.text('Kaydet ve doğrula'));
      await tester.pumpAndSettle();

      expect(find.text('Kişi kaydedilsin mi?'), findsOneWidget);

      await tester.tap(find.text('Evet, kaydet'));
      await tester.pumpAndSettle();

      final stored = await repository.load();

      expect(stored.hasVerifiedContact, isTrue);
      expect(stored.emergencyNumber, '+905551112233');
      expect(call.prepareCount, 1);
      expect(find.text('Doğrulandı: Ayşe, +905551112233'), findsOneWidget);
    });

    testWidgets('onay verilmezse kaydedilmez', (tester) async {
      await pumpSettings(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Telefon numarası'),
        '+905551112233',
      );
      await tester.tap(find.text('Kaydet ve doğrula'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      expect((await repository.load()).emergencyNumber, isEmpty);
      expect(call.prepareCount, 0);
    });

    testWidgets('kişi silinince alanlar boşalır, doğrulama kalkar',
        (tester) async {
      await repository.save(
        UserSettings(
          emergencyName: 'Ayşe',
          emergencyNumber: '+905551112233',
          emergencyVerifiedAt: DateTime(2026, 1, 1),
        ),
      );
      await pumpSettings(tester);

      await tester.tap(find.text('Kişiyi sil'));
      await tester.pumpAndSettle();

      expect(find.textContaining('tanımlı değil'), findsOneWidget);
      expect((await repository.load()).hasVerifiedContact, isFalse);
      expect(find.text('Ayşe'), findsNothing);
    });
  });

  testWidgets('ana ekranın Ayarlar düğmesi sayfayı açar', (tester) async {
    await pumpSettings(tester, home: const HomePage());

    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsPage), findsOneWidget);
  });
}
