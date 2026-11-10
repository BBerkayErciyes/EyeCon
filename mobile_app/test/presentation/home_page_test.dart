import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/search_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/pipeline/obstacle_report.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/presentation/pages/app_shell.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';

import '../fakes/fakes.dart';
import '../support/test_container.dart';

class _PushAssistant extends AssistantController {
  void push(ObstacleReport report) =>
      state = state.copyWith(lastReport: report);

  void setPhase(AssistantPhase phase) => state = state.copyWith(phase: phase);
}

void main() {
  late FakeTts tts;
  late FakeConnection connection;
  late FakeSignalSource source;
  late FakeFrameSource frames;
  late FakeTextReader reader;

  setUp(() {
    tts = FakeTts();
    connection = FakeConnection();
    source = FakeSignalSource();
    frames = FakeFrameSource();
    reader = FakeTextReader();
  });

  Future<void> pumpHome(
    WidgetTester tester, {
    AppEnvironment environment = AppEnvironment.mock,
    List<Override> extra = const [],
    // Prompt 55: moved actions live on the shell's tabs (phone/mock).
    Widget home = const HomePage(),
  }) async {
    // Yatay (görüntü solda, denetimler sağda) yerleşim ve tüm düğmeler görünsün.
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...extra,
          appEnvironmentProvider.overrideWithValue(environment),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(connection),
          signalSourceProvider.overrideWithValue(source),
          textReaderProvider.overrideWithValue(reader),
          barcodeReaderProvider.overrideWithValue(FakeBarcodeReader()),
          metricsLogProvider.overrideWithValue((_) {}),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(home: home),
      ),
    );
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(of: find.byType(ShellBar), matching: find.text(label)),
    );
    await tester.pumpAndSettle();
  }

  FilledButton buttonLabeled(WidgetTester tester, String label) {
    return tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, label),
    );
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(
        tester.element(find.byType(HomePage, skipOffstage: false)),
      );

  testWidgets('açılışta Beklemede; Başlat açık, Durdur kapalı', (tester) async {
    await pumpHome(tester);

    expect(find.text('Beklemede'), findsOneWidget);
    expect(buttonLabeled(tester, 'Başlat').onPressed, isNotNull);
    expect(buttonLabeled(tester, 'Durdur').onPressed, isNull);
  });

  testWidgets('Başlat → Çalışıyor; Durdur → Durduruldu', (tester) async {
    await pumpHome(tester);

    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    expect(find.text('Çalışıyor'), findsOneWidget);
    expect(buttonLabeled(tester, 'Başlat').onPressed, isNull);
    expect(buttonLabeled(tester, 'Durdur').onPressed, isNotNull);

    await tester.tap(find.text('Durdur'));
    await tester.pumpAndSettle();

    expect(find.text('Durduruldu'), findsOneWidget);
    expect(find.text('Asistan durduruldu.'), findsOneWidget);
    expect(buttonLabeled(tester, 'Başlat').onPressed, isNotNull);
  });

  testWidgets('TTS sorunu varsa çalışır ve uyarı kartı gösterilir', (
    tester,
  ) async {
    tts.status = TtsStatus.languageMissing;

    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    expect(find.text('Çalışıyor'), findsOneWidget);
    expect(
      find.textContaining('Türkçe ses paketi yüklü değil'),
      findsOneWidget,
    );
  });

  testWidgets('gözlük bağlantısı kopunca Bağlantı hatası gösterilir', (
    tester,
  ) async {
    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    connection.emit(DeviceConnectionState.listening);
    await tester.pumpAndSettle();

    expect(find.text('Bağlantı hatası'), findsOneWidget);
    expect(find.textContaining('Gözlük bağlı değil'), findsOneWidget);

    connection.emit(DeviceConnectionState.connected);
    await tester.pumpAndSettle();

    expect(find.text('Çalışıyor'), findsOneWidget);
  });

  testWidgets('gözlük modu: ağa katılınamadı → Bağlantı hatası ve Yeniden dene '
      '(retry çağrılır)', (tester) async {
    final retries = <int>[];

    await pumpHome(
      tester,
      environment: AppEnvironment.device,
      extra: [deviceRetryProvider.overrideWithValue(() => retries.add(1))],
    );
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    connection.emit(DeviceConnectionState.networkFailed);
    await tester.pumpAndSettle();

    expect(find.text('Bağlantı hatası'), findsOneWidget);
    expect(find.textContaining('Gözlük ağına katılınamadı'), findsOneWidget);

    await tester.tap(find.text('Yeniden dene'));
    await tester.pump();

    expect(retries, [1]);

    // "Bağlanıyor…" süresinin zamanlayıcısı bitsin.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('telefon/mock modunda Yeniden dene düğmesi yoktur', (
    tester,
  ) async {
    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    connection.emit(DeviceConnectionState.networkFailed);
    await tester.pumpAndSettle();

    expect(find.text('Yeniden dene'), findsNothing);
  });

  // Updated (prompt 45): raw error text must never reach a normal user, so the
  // card shows a generic sentence; the raw text lives on the developer screen.
  testWidgets('başlatma başarısız olursa genel hata cümlesi gösterilir', (
    tester,
  ) async {
    source.failOnStart = StateError('port kullanımda');

    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    expect(find.text('Başlatılamadı'), findsOneWidget);
    expect(find.textContaining('port kullanımda'), findsNothing);
    expect(find.textContaining('Asistan başlatılamadı'), findsWidgets);
    expect(buttonLabeled(tester, 'Başlat').onPressed, isNotNull);
  });

  testWidgets('kaynak kendiliğinden bitince Durduruldu ve neden gösterilir', (
    tester,
  ) async {
    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    tts.finishCurrent(); // "Asistan hazır." bitsin
    source.finish();
    await tester.pumpAndSettle();

    expect(find.text('Durduruldu'), findsOneWidget);
    expect(find.text('Senaryo tamamlandı.'), findsOneWidget);
  });

  testWidgets('düğmeler ve durum ekran okuyucu etiketlerine sahiptir', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await pumpHome(tester, home: const AppShell());

    expect(find.bySemanticsLabel(RegExp('^Asistanı başlat')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Asistanı durdur')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Beklemede\\.')), findsOneWidget);

    // "Metin oku" moved to the Metin ve barkod tab.
    await openTab(tester, 'Metin ve barkod');
    expect(find.bySemanticsLabel(RegExp('^Metin oku')), findsOneWidget);

    handle.dispose();
  });

  testWidgets(
    'canlı görüntü paneli, önizleme olmayan ortamda yer tutucu gösterir',
    (tester) async {
      await pumpHome(tester, home: const AppShell());
      await openTab(tester, 'Nesne tanıma');

      expect(find.textContaining('yalnızca telefon modunda'), findsOneWidget);
    },
  );

  testWidgets('Metin Oku asistan çalışmıyorken kapalı, çalışırken açıktır', (
    tester,
  ) async {
    await pumpHome(tester, home: const AppShell());
    await openTab(tester, 'Metin ve barkod');

    expect(buttonLabeled(tester, 'Metin Oku').onPressed, isNull);

    await openTab(tester, 'Ana ekran');
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();
    await openTab(tester, 'Metin ve barkod');

    expect(buttonLabeled(tester, 'Metin Oku').onPressed, isNotNull);
  });

  testWidgets('Metin Oku: okunan metin kartta görünür ve sesli okunur', (
    tester,
  ) async {
    reader.result = 'Merhaba   dünya\n';
    frames.onRequestCapture = () =>
        frames.controller.add(frameAt(1, DateTime.now()));

    await pumpHome(tester, home: const AppShell());
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    await openTab(tester, 'Metin ve barkod');
    await tester.tap(find.text('Metin Oku'));
    await tester.pumpAndSettle();

    expect(find.text('Okunan metin'), findsOneWidget);
    // Okuma kartı Metin ve barkod sekmesinde, "Son sonuç" kartı Ana ekranda
    // aynı metni gösterir (önceden ikisi aynı sayfadaydı).
    expect(find.text('Merhaba dünya'), findsOneWidget);
    await openTab(tester, 'Ana ekran');
    expect(find.text('Merhaba dünya'), findsOneWidget);
    expect(find.textContaining('Son sonuç · Metin'), findsOneWidget);
    expect(tts.spoken.last, 'Merhaba dünya');
  });

  testWidgets(
    'Eşya Bul: seçim arama modunu açar, banner gösterir ve sesli bildirir',
    (tester) async {
      await pumpHome(tester, home: const AppShell());
      await openTab(tester, 'Nesne tanıma');

      // Prompt 55: "Eşya Bul" lives on the Nesne tanıma tab.
      await tester.ensureVisible(find.text('Arama kapalı'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arama kapalı'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('şişe').last);
      await tester.pumpAndSettle();

      expect(
        containerOf(tester).read(searchTargetProvider)?.className,
        'bottle',
      );
      expect(find.textContaining('Arama modu açık: şişe'), findsOneWidget);
      expect(
        tts.spoken,
        contains('Arama modu: şişe aranıyor. Diğer engel uyarıları kapalı.'),
      );
    },
  );

  testWidgets('kare başına rapor güncellemesi HomePage yeniden kurulmaz; '
      'son analiz kartı güncellenir', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeTtsOverrides(),
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          assistantControllerProvider.overrideWith(_PushAssistant.new),
          metricsLogProvider.overrideWithValue((_) {}),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
          deviceRepositoryProvider.overrideWithValue(
            InMemoryDeviceRepository(),
          ),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: AppShell()),
      ),
    );
    // "Son analiz" moved to the Metin ve barkod tab (Home stays the one under test).
    await openTab(tester, 'Metin ve barkod');

    var pageRebuilds = 0;

    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is HomePage) pageRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    final assistant =
        ProviderScope.containerOf(
              tester.element(find.byType(HomePage, skipOffstage: false)),
            ).read(assistantControllerProvider.notifier)
            as _PushAssistant;

    expect(find.text('Henüz analiz yok.'), findsOneWidget);

    for (var i = 0; i < 5; i++) {
      assistant.push(
        const ObstacleReport(
          kind: ReportKind.vision,
          obstacles: [],
          frameSequence: 1,
        ),
      );
      await tester.pump();
    }

    expect(find.text('Engel yok.'), findsOneWidget);
    expect(pageRebuilds, 0);

    // Kontrol: durum alanı değişince sayfa gerçekten yeniden kurulur (kanca çalışıyor).
    assistant.setPhase(AssistantPhase.stopped);
    await tester.pump();

    expect(pageRebuilds, greaterThan(0));
  });
}
