import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_record.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/settings_page.dart';

import '../fakes/fakes.dart';

void main() {
  late InMemorySettingsRepository repository;
  late FakeTts tts;
  late FakeEmergencyCall call;
  late InMemoryDeviceRepository devices;
  late InMemorySecretStore secrets;

  setUp(() {
    repository = InMemorySettingsRepository();
    tts = FakeTts();
    call = FakeEmergencyCall();
    devices = InMemoryDeviceRepository();
    secrets = InMemorySecretStore();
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
          deviceRepositoryProvider.overrideWithValue(devices),
          secretStoreProvider.overrideWithValue(secrets),
        ],
        child: MaterialApp(home: home ?? const SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('kayıtlı değerler ve doğrulanmış kişi gösterilir', (
    tester,
  ) async {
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
    expect(find.text('Onaylandı: Ayşe, +905551112233'), findsOneWidget);
    expect(find.text('Ayşe'), findsOneWidget);
  });

  testWidgets('tüm denetimlerin ekran okuyucu etiketi vardır', (tester) async {
    final handle = tester.ensureSemantics();

    await pumpSettings(tester);

    expect(find.bySemanticsLabel(RegExp('Konuşma hızı')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('^Ses düzeyi')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Titreşim şiddeti')), findsOneWidget);
    expect(find.bySemanticsLabel('Kişi adı'), findsOneWidget);
    expect(find.bySemanticsLabel('Telefon numarası'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Acil durum kişisini kaydet ve onayla')),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp('^Ses ve titreşim')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('^Acil durum kişisi')), findsWidgets);

    handle.dispose();
  });

  testWidgets('kaydırıcı bırakılınca değer kaydedilir ve TTS\'e uygulanır', (
    tester,
  ) async {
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

      await tester.enterText(
        find.widgetWithText(TextField, 'Telefon numarası'),
        'abc',
      );
      await tester.tap(find.text('Kaydet ve onayla'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Evet, kaydet'));
      await tester.pumpAndSettle();

      expect(find.text('Geçerli bir telefon numarası girin.'), findsOneWidget);
      expect((await repository.load()).emergencyNumber, isEmpty);
    });

    testWidgets('onaylanırsa kaydedilir, doğrulanır, izin istenir', (
      tester,
    ) async {
      await pumpSettings(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Kişi adı'),
        'Ayşe',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Telefon numarası'),
        '+90 555 111 22 33',
      );
      await tester.tap(find.text('Kaydet ve onayla'));
      await tester.pumpAndSettle();

      expect(find.text('Kişi kaydedilsin mi?'), findsOneWidget);

      await tester.tap(find.text('Evet, kaydet'));
      await tester.pumpAndSettle();

      final stored = await repository.load();

      expect(stored.hasVerifiedContact, isTrue);
      expect(stored.emergencyNumber, '+905551112233');
      expect(call.prepareCount, 1);
      expect(find.text('Onaylandı: Ayşe, +905551112233'), findsOneWidget);
    });

    testWidgets('onay verilmezse kaydedilmez', (tester) async {
      await pumpSettings(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Telefon numarası'),
        '+905551112233',
      );
      await tester.tap(find.text('Kaydet ve onayla'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      expect((await repository.load()).emergencyNumber, isEmpty);
      expect(call.prepareCount, 0);
    });

    testWidgets('kişi silinince alanlar boşalır, doğrulama kalkar', (
      tester,
    ) async {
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
      await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Acil durum kişisi tanımlı değil'),
        findsOneWidget,
      );
      expect((await repository.load()).hasVerifiedContact, isFalse);
      expect(find.text('Ayşe'), findsNothing);
    });
  });

  group('gözlük eşleştirme', () {
    Finder ssidField() =>
        find.widgetWithText(TextField, 'Gözlük ağ adı (SSID)');
    Finder passphraseField() =>
        find.widgetWithText(TextField, 'Gözlük Wi-Fi parolası');

    testWidgets('başlangıçta tanımlı değil; parola alanı gizli', (
      tester,
    ) async {
      await pumpSettings(tester);

      expect(find.textContaining('Gözlük tanımlı değil'), findsOneWidget);
      expect(tester.widget<TextField>(passphraseField()).obscureText, isTrue);
    });

    testWidgets('kaydedilir: SSID Device kaydında, parola güvenli depoda', (
      tester,
    ) async {
      await pumpSettings(tester);

      await tester.enterText(ssidField(), 'EyeCon-A1B2');
      await tester.enterText(passphraseField(), 'gizli-parola');
      await tester.tap(find.text('Gözlüğü kaydet'));
      await tester.pumpAndSettle();

      expect(devices.records.single.ssid, 'EyeCon-A1B2');
      expect(secrets.values.values, ['gizli-parola']);
      expect(find.text('Kayıtlı gözlük: EyeCon-A1B2'), findsOneWidget);

      // Parola alanı temizlenir; değer ekranda kalmaz.
      expect(
        tester.widget<TextField>(passphraseField()).controller!.text,
        isEmpty,
      );
    });

    testWidgets('geçersiz bilgi hata gösterir ve kaydedilmez', (tester) async {
      await pumpSettings(tester);

      await tester.enterText(ssidField(), '');
      await tester.enterText(passphraseField(), 'kisa');
      await tester.tap(find.text('Gözlüğü kaydet'));
      await tester.pumpAndSettle();

      expect(find.text('Gözlüğün ağ adını girin.'), findsOneWidget);
      expect(
        find.text('Parola 8 ile 63 karakter arasında olmalı.'),
        findsOneWidget,
      );
      expect(devices.records, isEmpty);
      expect(secrets.values, isEmpty);
    });

    testWidgets('kayıtlı gözlük açılışta gösterilir; silinince temizlenir', (
      tester,
    ) async {
      await secrets.write('device_psk:EyeCon-A1B2', 'gizli-parola');
      await devices.save(
        DeviceRecord(
          hwId: 'EyeCon-A1B2',
          ssid: 'EyeCon-A1B2',
          pskKey: 'device_psk:EyeCon-A1B2',
          pairedAt: DateTime(2026, 1, 1),
        ),
      );

      await pumpSettings(tester);

      expect(find.text('Kayıtlı gözlük: EyeCon-A1B2'), findsOneWidget);
      expect(
        tester.widget<TextField>(ssidField()).controller!.text,
        'EyeCon-A1B2',
      );

      await tester.tap(find.text('Gözlüğü sil'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
      await tester.pumpAndSettle();

      expect(devices.records, isEmpty);
      expect(secrets.values, isEmpty);
      expect(find.textContaining('Gözlük tanımlı değil'), findsOneWidget);
    });

    testWidgets('etiketler ekran okuyucu için vardır', (tester) async {
      final handle = tester.ensureSemantics();

      await pumpSettings(tester);

      expect(find.bySemanticsLabel('Gözlük ağ adı (SSID)'), findsOneWidget);
      expect(find.bySemanticsLabel('Gözlük Wi-Fi parolası'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp('^Gözlüğün ağ adını ve parolasını kaydet'),
        ),
        findsOneWidget,
      );

      handle.dispose();
    });
  });

  testWidgets('alt çubuğun Ayarlar sekmesi sayfayı açar', (tester) async {
    // Prompt 55: in phone/mock Settings is a bottom-bar tab (no app bar icon).
    await pumpSettings(tester, home: const AppShell());

    await tester.tap(
      find.descendant(
        of: find.byType(ShellBar),
        matching: find.text('Ayarlar'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SettingsPage), findsOneWidget);
  });
}
