import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/search_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/tts_port.dart';
import 'package:mobile_app/presentation/pages/home_page.dart';

import '../fakes/fakes.dart';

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

  Future<void> pumpHome(WidgetTester tester) async {
    // Yatay (görüntü solda, denetimler sağda) yerleşim ve tüm düğmeler görünsün.
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          ttsProvider.overrideWithValue(tts),
          hapticProvider.overrideWithValue(FakeHaptic()),
          frameSourceProvider.overrideWithValue(frames),
          distanceSensorProvider.overrideWithValue(FakeDistanceSensor()),
          objectDetectorProvider.overrideWithValue(FakeDetector()),
          deviceConnectionProvider.overrideWithValue(connection),
          signalSourceProvider.overrideWithValue(source),
          textReaderProvider.overrideWithValue(reader),
          metricsLogProvider.overrideWithValue((_) {}),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
  }

  FilledButton buttonLabeled(WidgetTester tester, String label) {
    return tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, label),
    );
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(HomePage)));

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

  testWidgets('TTS sorunu varsa çalışır ve uyarı kartı gösterilir', (tester) async {
    tts.status = TtsStatus.languageMissing;

    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    expect(find.text('Çalışıyor'), findsOneWidget);
    expect(find.textContaining('Türkçe ses paketi yüklü değil'), findsOneWidget);
  });

  testWidgets('gözlük bağlantısı kopunca Bağlantı hatası gösterilir',
      (tester) async {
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

  testWidgets('başlatma başarısız olursa hata nedeni gösterilir', (tester) async {
    source.failOnStart = StateError('port kullanımda');

    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    expect(find.text('Başlatılamadı'), findsOneWidget);
    expect(find.textContaining('port kullanımda'), findsOneWidget);
    expect(buttonLabeled(tester, 'Başlat').onPressed, isNotNull);
  });

  testWidgets('kaynak kendiliğinden bitince Durduruldu ve neden gösterilir',
      (tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    tts.finishCurrent(); // "Asistan hazır." bitsin
    source.finish();
    await tester.pumpAndSettle();

    expect(find.text('Durduruldu'), findsOneWidget);
    expect(find.text('Senaryo tamamlandı.'), findsOneWidget);
  });

  testWidgets('düğmeler ve durum ekran okuyucu etiketlerine sahiptir',
      (tester) async {
    final handle = tester.ensureSemantics();

    await pumpHome(tester);

    expect(find.bySemanticsLabel(RegExp('^Asistanı başlat')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Asistanı durdur')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Metin oku')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Beklemede\\.')), findsOneWidget);

    handle.dispose();
  });

  testWidgets('canlı görüntü paneli, önizleme olmayan ortamda yer tutucu gösterir',
      (tester) async {
    await pumpHome(tester);

    expect(find.textContaining('yalnızca telefon modunda'), findsOneWidget);
  });

  testWidgets('Metin Oku asistan çalışmıyorken kapalı, çalışırken açıktır',
      (tester) async {
    await pumpHome(tester);

    expect(buttonLabeled(tester, 'Metin Oku').onPressed, isNull);

    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    expect(buttonLabeled(tester, 'Metin Oku').onPressed, isNotNull);
  });

  testWidgets('Metin Oku: okunan metin kartta görünür ve sesli okunur',
      (tester) async {
    reader.result = 'Merhaba   dünya\n';
    frames.onRequestCapture =
        () => frames.controller.add(frameAt(1, DateTime.now()));

    await pumpHome(tester);
    await tester.tap(find.text('Başlat'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Metin Oku'));
    await tester.pumpAndSettle();

    expect(find.text('Okunan metin'), findsOneWidget);
    expect(find.text('Merhaba dünya'), findsOneWidget);
    expect(tts.spoken.last, 'Merhaba dünya');
  });

  testWidgets('Eşya Bul: seçim arama modunu açar, banner gösterir ve sesli bildirir',
      (tester) async {
    await pumpHome(tester);

    await tester.tap(find.text('Arama kapalı'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('şişe').last);
    await tester.pumpAndSettle();

    expect(containerOf(tester).read(searchTargetProvider)?.className, 'bottle');
    expect(find.textContaining('Arama modu açık: şişe'), findsOneWidget);
    expect(
      tts.spoken,
      contains('Arama modu: şişe aranıyor. Diğer engel uyarıları kapalı.'),
    );
  });
}
