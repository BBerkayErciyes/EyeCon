import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/presentation/pages/settings/glasses_page.dart';
import 'package:mobile_app/presentation/widgets/mode_selector.dart';

import '../fakes/fakes.dart';

void main() {
  late FakeModePort mode;

  setUp(() => mode = FakeModePort());

  Future<void> pump(WidgetTester tester, {bool wholePage = false}) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ttsProvider.overrideWithValue(FakeTts()),
          modePortProvider.overrideWithValue(mode),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(),
          ),
        ],
        child: MaterialApp(
          home: wholePage
              ? const GlassesPage()
              : const Scaffold(
                  body: Padding(
                    padding: EdgeInsets.all(16),
                    child: ModeSelector(),
                  ),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Ayarlar sayfasında "Güç modu" bölümü vardır', (tester) async {
    await pump(tester, wholePage: true);

    expect(find.text('Güç modu'), findsOneWidget);
    expect(find.byType(ModeSelector), findsOneWidget);
  });

  testWidgets('mevcut kullanıcı modu seçili gösterilir', (tester) async {
    mode.state = const ModeState(
      userMode: OperatingMode.saver,
      power: PowerState.active,
    );

    await pump(tester);

    final button = tester.widget<RadioGroup<OperatingMode>>(
      find.byType(RadioGroup<OperatingMode>),
    );

    expect(button.groupValue, OperatingMode.saver);
    expect(find.text('Yakın engelde görüntü alınır.'), findsOneWidget);
  });

  testWidgets('seçim ModePort.setMode ile gönderilir', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Tam'));
    await tester.pumpAndSettle();

    expect(mode.setModes, [OperatingMode.full]);
  });

  testWidgets('iyimser güncelleme yok: seçili mod portun bildirdiği moddur', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Tam'));
    await tester.pumpAndSettle();

    var button = tester.widget<RadioGroup<OperatingMode>>(
      find.byType(RadioGroup<OperatingMode>),
    );

    expect(button.groupValue, OperatingMode.home, reason: 'MODE_STATE gelmedi');

    mode.emit(
      const ModeState(
        userMode: OperatingMode.full,
        power: PowerState.active,
        effective: OperatingMode.full,
      ),
    );
    await tester.pumpAndSettle();

    button = tester.widget<RadioGroup<OperatingMode>>(
      find.byType(RadioGroup<OperatingMode>),
    );

    expect(button.groupValue, OperatingMode.full);
  });

  testWidgets('reddedilen seçim kullanıcıya söylenir', (tester) async {
    mode.setModeResult = false;

    await pump(tester);

    await tester.tap(find.text('Tam'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Tam modu şu an seçilemiyor'), findsOneWidget);
  });

  testWidgets('pil nedeniyle sınırlıysa geçerli mod ayrıca gösterilir', (
    tester,
  ) async {
    mode.state = const ModeState(
      userMode: OperatingMode.full,
      effective: OperatingMode.saver,
      overrideKind: ModeOverride.lowBattery,
      power: PowerState.active,
    );

    await pump(tester);

    expect(find.textContaining('Şu an geçerli: Tasarruf'), findsOneWidget);
  });

  test('etiketler', () {
    expect(modeLabel(OperatingMode.home), 'Ev');
    expect(modeLabel(OperatingMode.saver), 'Tasarruf');
    expect(modeLabel(OperatingMode.full), 'Tam');
  });
}
