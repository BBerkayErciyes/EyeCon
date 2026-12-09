import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/settings/connection_test_controller.dart';
import 'package:mobile_app/data/device/device_connection_config.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/ports/device_network_port.dart';
import 'package:mobile_app/presentation/pages/settings/glasses_page.dart';
import 'package:mobile_app/presentation/widgets/settings_parts.dart';
import 'package:mobile_app/presentation/widgets/connection_test_button.dart';

import '../fakes/fakes.dart';

const _ssid = 'EyeCon-A1B2';
const _passphrase = 'gizli-parola-77';

class _PhaseAssistant extends AssistantController {
  final AssistantPhase initial;

  _PhaseAssistant(this.initial);

  @override
  AssistantState build() => AssistantState(phase: initial);
}

void main() {
  late FakeDeviceNetwork network;

  setUp(() => network = FakeDeviceNetwork());

  List<Override> overrides(
    AppEnvironment environment, {
    AssistantPhase phase = AssistantPhase.idle,
  }) => [
    appEnvironmentProvider.overrideWithValue(environment),
    deviceNetworkPortProvider.overrideWithValue(network),
    assistantControllerProvider.overrideWith(() => _PhaseAssistant(phase)),
  ];

  /// Düğme tek başına (sabit alan değerleriyle).
  Future<void> pumpButton(
    WidgetTester tester, {
    AppEnvironment environment = AppEnvironment.device,
    AssistantPhase phase = AssistantPhase.idle,
    List<Override> extra = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...overrides(environment, phase: phase),
          ...extra,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                ConnectionTestButton(
                  ssid: () => _ssid,
                  passphrase: () => _passphrase,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  OutlinedButton button(WidgetTester tester) =>
      tester.widget<OutlinedButton>(find.byType(OutlinedButton));

  testWidgets('başarı: mesaj ekranda ve canlı bölge olarak okunur; leave', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await pumpButton(tester);

    expect(find.text('Bağlantıyı dene'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('onay penceresi gösterebilir')),
      findsOneWidget,
    );

    await tester.tap(find.text('Bağlantıyı dene'));
    await tester.pumpAndSettle();

    expect(network.joins.single.ssid, _ssid);
    expect(network.leaveCount, 1);

    final message = find.text('Gözlük ağına bağlanıldı.');

    expect(message, findsOneWidget);
    expect(
      tester.getSemantics(message),
      matchesSemantics(label: 'Gözlük ağına bağlanıldı.', isLiveRegion: true),
    );

    semantics.dispose();
  });

  testWidgets('başarısızlık mesajı gizli bilgi içermez', (tester) async {
    network.failWith = const NetworkJoinException('unavailable', _ssid);

    await pumpButton(tester);
    await tester.tap(find.text('Bağlantıyı dene'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Gözlük ağına katılınamadı'), findsOneWidget);
    expect(find.textContaining(_ssid), findsNothing);
    expect(find.textContaining(_passphrase), findsNothing);
    expect(network.leaveCount, 1);
  });

  testWidgets('deneme sürerken "Deneniyor…", devre dışı; ikinci basış yok', (
    tester,
  ) async {
    network.gate = Completer<void>();

    await pumpButton(tester);
    await tester.tap(find.text('Bağlantıyı dene'));
    await tester.pump();

    expect(find.text('Deneniyor…'), findsOneWidget);
    expect(button(tester).onPressed, isNull);

    await tester.tap(find.text('Deneniyor…'), warnIfMissed: false);
    await tester.pump();
    expect(network.joins, hasLength(1));

    network.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.text('Bağlantıyı dene'), findsOneWidget);
    expect(network.leaveCount, 1);
  });

  for (final phase in [
    AssistantPhase.starting,
    AssistantPhase.running,
    AssistantPhase.stopping,
  ]) {
    testWidgets('asistan ${phase.name}: "Önce durdurun", devre dışı', (
      tester,
    ) async {
      await pumpButton(tester, phase: phase);

      expect(find.text('Önce durdurun'), findsOneWidget);
      expect(button(tester).onPressed, isNull);

      await tester.tap(find.text('Önce durdurun'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(network.joins, isEmpty);
      expect(network.leaveCount, 0);
    });
  }

  for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
    testWidgets('${environment.name}: düğme yok', (tester) async {
      await pumpButton(tester, environment: environment);

      expect(find.text('Bağlantıyı dene'), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
    });
  }

  group('platform', () {
    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.fuchsia,
    ]) {
      testWidgets('${platform.name}: düğme gizli (gerçek sağlayıcı)', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await pumpButton(tester);

        expect(find.text('Bağlantıyı dene'), findsNothing);
        expect(find.byType(OutlinedButton), findsNothing);

        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('android: düğme görünür (gerçek sağlayıcı)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await pumpButton(tester);

      expect(find.text('Bağlantıyı dene'), findsOneWidget);

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('sağlayıcı enjekte edilebilir: desteklenmiyorsa gizli', (
      tester,
    ) async {
      await pumpButton(
        tester,
        extra: [
          connectionTestPlatformSupportedProvider.overrideWithValue(false),
        ],
      );

      expect(find.byType(OutlinedButton), findsNothing);
    });
  });

  group('EYECON_NET', () {
    testWidgets('none (debug/profile): devre dışı, açıklama okunur', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();

      await pumpButton(
        tester,
        extra: [
          deviceConnectionConfigProvider.overrideWithValue(
            DeviceConnectionConfig(net: 'none', isRelease: false),
          ),
        ],
      );

      expect(button(tester).onPressed, isNull);
      expect(
        find.text('Gerçek Wi-Fi katılması kapalı (EYECON_NET=none).'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          RegExp(r'Gerçek Wi-Fi katılması kapalı \(EYECON_NET=none\)'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Bağlantıyı dene'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(network.joins, isEmpty);
      expect(network.leaveCount, 0);

      semantics.dispose();
    });

    testWidgets('release benzeri: none yok sayılır, düğme normal çalışır', (
      tester,
    ) async {
      await pumpButton(
        tester,
        extra: [
          deviceConnectionConfigProvider.overrideWithValue(
            DeviceConnectionConfig(net: 'none', isRelease: true),
          ),
        ],
      );

      expect(find.textContaining('EYECON_NET'), findsNothing);
      expect(button(tester).onPressed, isNotNull);

      await tester.tap(find.text('Bağlantıyı dene'));
      await tester.pumpAndSettle();

      expect(network.joins, hasLength(1));
      expect(network.leaveCount, 1);
      expect(find.text('Gözlük ağına bağlanıldı.'), findsOneWidget);
    });

    testWidgets('wifi (varsayılan): normal', (tester) async {
      await pumpButton(
        tester,
        extra: [
          deviceConnectionConfigProvider.overrideWithValue(
            DeviceConnectionConfig(net: 'wifi', isRelease: false),
          ),
        ],
      );

      expect(button(tester).onPressed, isNotNull);
      expect(find.textContaining('EYECON_NET'), findsNothing);
    });
  });

  group('Ayarlar sayfası', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      AppEnvironment environment,
    ) async {
      tester.view.physicalSize = const Size(900, 2800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(environment),
            settingsRepositoryProvider.overrideWithValue(
              InMemorySettingsRepository(),
            ),
            ttsProvider.overrideWithValue(FakeTts()),
            emergencyCallPortProvider.overrideWithValue(FakeEmergencyCall()),
            deviceRepositoryProvider.overrideWithValue(
              InMemoryDeviceRepository(),
            ),
            secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          ],
          child: const MaterialApp(home: GlassesPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('gözlük modu: girilen değerlerle dener, kaydetmez', (
      tester,
    ) async {
      await pumpSettings(tester, AppEnvironment.device);

      await tester.enterText(
        find.widgetWithText(SettingsField, 'Gözlük ağ adı (SSID)'),
        _ssid,
      );
      await tester.enterText(
        find.widgetWithText(SettingsField, 'Gözlük Wi-Fi parolası'),
        _passphrase,
      );
      await tester.tap(find.text('Bağlantıyı dene'));
      await tester.pumpAndSettle();

      expect(network.joins.single, (ssid: _ssid, passphrase: _passphrase));
      expect(network.leaveCount, 1);
      expect(find.text('Gözlük ağına bağlanıldı.'), findsOneWidget);
      expect(
        find.text(
          'Gözlük tanımlı değil. Gözlükle bağlanmak için bilgileri girin.',
        ),
        findsOneWidget,
        reason: 'deneme kaydetmez',
      );
    });

    for (final environment in [AppEnvironment.phone, AppEnvironment.mock]) {
      testWidgets('${environment.name}: düğme yok', (tester) async {
        await pumpSettings(tester, environment);

        expect(find.text('Gözlük ağ adı (SSID)'), findsOneWidget);
        expect(find.text('Bağlantıyı dene'), findsNothing);
      });
    }
  });
}
