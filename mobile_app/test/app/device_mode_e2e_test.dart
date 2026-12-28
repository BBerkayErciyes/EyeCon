import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/ocr_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/app/providers/vision_providers.dart';
import 'package:mobile_app/application/assistant/connection_announcer.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/data/device/device_protocol_v2.dart';
import 'package:mobile_app/domain/ports/barcode_reader_port.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/device_events.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';

import '../fakes/fake_ws.dart';
import '../fakes/fakes.dart';

/// Konuşmayı beklemeden bitiren TTS.
class _InstantTts extends FakeTts {
  @override
  Future<void> speak(String text) {
    spoken.add(text);

    return Future<void>.value();
  }
}

/// `EYECON_ENV=device`: gerçek `WebSocketClientLink` + sahte WebSocket ve sahte
/// ağ katılımı; gözlük tarafı `FakeWsChannel` üzerinden elle oynanır.
class _Rig {
  final connector = FakeWsConnector();
  final network = FakeDeviceNetwork();
  final tts = _InstantTts();
  final call = FakeEmergencyCall();
  final log = InMemoryEventLogRepository();
  final recognitions = InMemoryRecognitionRepository();
  final detector = FakeDetector()
    ..autoResult = [detectionAt('chair', 0.1, 0.5)];
  final reader = FakeTextReader();
  final barcodes = FakeBarcodeReader();
  final settings = InMemorySettingsRepository(
    UserSettings(
      emergencyName: 'Ayşe',
      emergencyNumber: '+905551112233',
      emergencyVerifiedAt: DateTime(2026, 1, 1),
    ),
  );

  late final ProviderContainer container;

  _Rig() {
    container = ProviderContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(AppEnvironment.device),
        wsConnectorProvider.overrideWithValue(connector.call),
        deviceNetworkPortProvider.overrideWithValue(network),
        ttsProvider.overrideWithValue(tts),
        objectDetectorProvider.overrideWithValue(detector),
        textReaderProvider.overrideWithValue(reader),
        barcodeReaderProvider.overrideWithValue(barcodes),
        recognitionRepositoryProvider.overrideWithValue(recognitions),
        emergencyCallPortProvider.overrideWithValue(call),
        settingsRepositoryProvider.overrideWithValue(settings),
        eventLogRepositoryProvider.overrideWithValue(log),
        metricsLogProvider.overrideWithValue((_) {}),
      ],
    );
  }

  AssistantController get assistant =>
      container.read(assistantControllerProvider.notifier);

  AssistantState get state => container.read(assistantControllerProvider);

  FakeWsChannel get glasses => connector.last;

  Future<void> pairGlasses() async {
    await container
        .read(pairedDeviceStoreProvider)
        .save(ssid: 'EyeCon-1234', passphrase: 'gizli-parola');
  }

  Future<void> start() async {
    await pairGlasses();
    await assistant.start();
    await pumpEventQueue();
  }

  /// Gözlük HELLO gönderir ve el sıkışma tamamlanır.
  Future<void> hello([Uint8List? bytes]) async {
    glasses.receive(bytes ?? helloBytes(fw: '2.0.0'));
    await pumpEventQueue();
  }

  /// Firmware MODE_STATE gönderir: bağlantı "active" olur (düğme eylemleri için gerekli).
  Future<void> activate() => fromGlasses(modeStateBytes());

  /// Telefonun istediği kareyi gözlük olarak yollar.
  Future<void> answerCapture(int requestId) =>
      fromGlasses(frameBytes(requestId: requestId, reason: 2));

  Future<void> fromGlasses(Uint8List bytes) async {
    glasses.receive(bytes);
    await pumpEventQueue();
  }

  Future<void> dispose() async {
    await assistant.stop();
    container.dispose();
  }
}

void main() {
  late _Rig rig;

  setUp(() => rig = _Rig());
  tearDown(() => rig.dispose());

  group('gözlük modu uçtan uca', () {
    test(
      'ağa katılır, bağlanır, HELLO_ACK gönderir ve "Gözlük bağlandı." der',
      () async {
        await rig.start();

        expect(rig.state.phase, AssistantPhase.running);
        expect(rig.network.joins.single.ssid, 'EyeCon-1234');
        expect(rig.network.joins.single.passphrase, 'gizli-parola');
        expect(
          rig.connector.uris.single,
          Uri.parse('ws://192.168.4.1:8765/ws'),
        );

        await rig.hello();

        // HELLO_ACK: [0x80, sürüm, minUyumlu, durum]; durum 0 = kabul.
        final ack = rig.glasses.sentOfType(0x80).single;

        expect(ack.last, 0, reason: 'kabul edildi');
        expect(rig.state.connection, DeviceConnectionState.connected);
        expect(rig.tts.spoken, contains(kGlassesFirstConnectedText));

        // Bağlantı gözlük kaydına işlenir.
        final device = await rig.container
            .read(pairedDeviceStoreProvider)
            .active();

        expect(device?.firmware, '2.0.0');
        expect(device?.protoVersion, 2);
      },
    );

    test(
      'MODE_STATE ile mod değişir, bildirilir ve kalıcılaştırılır',
      () async {
        await rig.start();
        await rig.hello();

        await rig.fromGlasses(
          modeStateBytes(
            user: OperatingMode.saver.index,
            effective: OperatingMode.saver.index,
            cause: ModeCause.button.index,
          ),
        );

        final mode = rig.container.read(modePortProvider).state;

        expect(mode.userMode, OperatingMode.saver);
        expect(mode.effective, OperatingMode.saver);
        expect(
          rig.tts.spoken,
          contains('Tasarruf modu. Yakın engelde görüntü alınır.'),
        );
        expect((await rig.settings.load()).lastUserMode, OperatingMode.saver);
        expect(
          rig.log.entries.map((e) => e.type),
          contains(EventType.modeChange),
        );
      },
    );

    test(
      'MODE_SET gönderilir ve cevap firmware MODE_STATE ile gelir',
      () async {
        await rig.start();
        await rig.hello();

        final port = rig.container.read(modePortProvider);
        final result = port.setMode(OperatingMode.full);

        await pumpEventQueue();

        expect(rig.glasses.sentOfType(0x84).single.toList(), [
          0x84,
          OperatingMode.full.index,
        ]);

        await rig.fromGlasses(
          modeStateBytes(
            user: OperatingMode.full.index,
            effective: OperatingMode.full.index,
            cause: ModeCause.phone.index,
          ),
        );

        expect(await result, isTrue);
        expect(port.state.userMode, OperatingMode.full);
      },
    );

    test('düğme olayı olay günlüğüne yazılır', () async {
      await rig.start();
      await rig.hello();

      // Üçlü basış: mod döngüsünü firmware yürütür, telefonda ek etki yok.
      await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.triple.index));

      final entries = rig.log.entries
          .where((e) => e.type == EventType.button)
          .toList();

      expect(entries, hasLength(1));
      expect(entries.single.payload['gesture'], 'triple');
    });

    test(
      'SOS_EVENT -> arama -> SOS_ACK; tekrar gelen olay yeniden aranmaz',
      () async {
        await rig.start();
        await rig.hello();

        await rig.fromGlasses(sosBytes(1));

        expect(rig.call.calls, ['+905551112233']);

        final acks = rig.glasses.sentOfType(0x86);

        expect(acks.single.toList(), [0x86, SosOutcome.callPlaced.index]);
        expect(
          rig.tts.spoken,
          containsAll([
            startsWith('Bekleyen SOS. Acil kişi aranıyor'),
            'Arama başlatıldı.',
          ]),
        );

        // Firmware onayı almadıysa olayı yeniden gönderir: ikinci arama yok,
        // yalnızca onay tekrarlanır.
        await rig.fromGlasses(sosBytes(2));

        expect(rig.call.calls, hasLength(1));
        expect(rig.glasses.sentOfType(0x86), hasLength(2));
      },
    );
  });

  group('tek ve çift basış', () {
    test('tek basış: VGA kare istenir, nesneler okunur, kayda geçer', () async {
      await rig.start();
      await rig.hello();
      await rig.activate();

      await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.single.index));

      final request = rig.glasses.sentOfType(0x82).single;

      expect(
        request.toList(),
        DeviceProtocolV2.encodeCaptureRequest(
          CaptureResolution.vga,
          1,
        ).toList(),
      );

      await rig.answerCapture(1);

      expect(rig.tts.spoken.last, contains('sandalye'));

      final record = rig.recognitions.records.single;

      expect(record.kind, RecognitionKind.object);
      expect(record.trigger, RecognitionTrigger.buttonSingle);
      expect(rig.log.entries.map((e) => e.type), contains(EventType.button));
    });

    test(
      'tek basış: akıştaki başka kimlikli kare yok sayılır, doğru kare beklenir',
      () async {
        await rig.start();
        await rig.hello();
        await rig.activate();
        await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.single.index));

        // Akış karesi engel hattına gider ama tanıma isteğinin cevabı sayılmaz.
        await rig.fromGlasses(frameBytes(requestId: 0, reason: 1));
        expect(rig.recognitions.records, isEmpty);
        expect(rig.tts.spoken.where((t) => t.contains('sandalye')), isEmpty);

        await rig.answerCapture(1);

        expect(rig.recognitions.records, hasLength(1));
      },
    );

    test('çift basış: SVGA kare istenir, yazı OCR ile sesli okunur', () async {
      rig.reader.result = 'Çıkış';

      await rig.start();
      await rig.hello();
      await rig.activate();
      await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.double.index));

      expect(
        rig.glasses.sentOfType(0x82).single.toList(),
        DeviceProtocolV2.encodeCaptureRequest(
          CaptureResolution.svga,
          1,
        ).toList(),
      );

      await rig.answerCapture(1);

      expect(rig.tts.spoken, contains('Metin: Çıkış'));

      final record = rig.recognitions.records.single;

      expect(record.kind, RecognitionKind.text);
      expect(record.trigger, RecognitionTrigger.buttonDouble);
      expect(record.payload['text'], 'Çıkış');
      expect(rig.barcodes.calls, 1, reason: 'barkod önce aranır, bulunmadı');
    });

    test(
      'çift basış: metin yoksa aynı kareden barkod okunur (UC-04)',
      () async {
        rig.reader.result = '';
        rig.barcodes.result = const [
          BarcodeResult(value: '8690504', format: 'ean13'),
        ];

        await rig.start();
        await rig.hello();
        await rig.activate();
        await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.double.index));
        await rig.answerCapture(1);

        expect(rig.tts.spoken, contains('Barkod: 8 6 9 0 5 0 4'));
        expect(rig.reader.calls, 0, reason: 'barkod varsa OCR çalışmaz');
        expect(rig.recognitions.records.single.kind, RecognitionKind.barcode);
        expect(rig.log.entries.map((e) => e.type), contains(EventType.barcode));
      },
    );

    test(
      'bağlantı etkin değilken (MODE_STATE gelmeden) basış "bağlı değil" der',
      () async {
        await rig.start();
        await rig.hello();

        await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.single.index));

        expect(rig.tts.spoken, contains('Gözlük bağlı değil.'));
        expect(rig.glasses.sentOfType(0x82), isEmpty);
      },
    );

    test('okuma sürerken (çift basış) normal engel anonsları bekler', () async {
      rig.reader.result = 'Uzun yazı';

      await rig.start();
      await rig.hello();
      await rig.activate();
      await rig.fromGlasses(buttonBytes(gesture: ButtonGesture.double.index));

      expect(rig.container.read(announcementHoldProvider).active, isTrue);

      await rig.answerCapture(1);
      await pumpEventQueue();

      expect(
        rig.container.read(announcementHoldProvider).active,
        isFalse,
        reason: 'konuşma bitince serbest (anlık TTS)',
      );
    });
  });

  group('protokol sürümü uyuşmazlığı', () {
    test(
      'v1 gözlük: kullanıcıya söylenir, bağlantı 4001 ile kapanır',
      () async {
        await rig.start();
        await rig.hello(helloBytes(version: 1, minCompatible: 1, fw: '1.0.0'));

        expect(rig.state.connection, DeviceConnectionState.incompatible);
        expect(rig.glasses.closeCode, 4001);
        expect(
          rig.glasses.sentOfType(0x80).single.last,
          1,
          reason: 'reddedildi',
        );
        expect(
          rig.tts.spoken.where((t) => t.contains('uyumlu değil')),
          hasLength(1),
        );
        expect(
          rig.log.entries.map((e) => e.type),
          contains(EventType.handshakeFail),
        );

        // Yeniden denenmez: tek bağlantı girişimi vardır.
        expect(rig.connector.channels, hasLength(1));
        expect(
          rig.tts.spoken.where((t) => t.startsWith('Gözlük bağlandı.')),
          isEmpty,
        );
      },
    );

    test(
      'gözlük uyumsuzluğu kendisi bulup 4001 ile kapatırsa aynı sonuç',
      () async {
        await rig.start();
        await rig.hello();
        expect(rig.state.connection, DeviceConnectionState.connected);

        rig.glasses.peerClose(4001);
        await pumpEventQueue();

        expect(rig.state.connection, DeviceConnectionState.incompatible);
        expect(
          rig.tts.spoken.where((t) => t.contains('uyumlu değil')),
          hasLength(1),
        );
        expect(
          rig.log.entries.map((e) => e.type),
          contains(EventType.handshakeFail),
        );

        // Yeniden bağlanma döngüsü yok (ilk geri çekilme adımı 0,5 sn).
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(rig.connector.channels, hasLength(1));
      },
    );

    test('gözlük bizden yeni bir sürüm bekliyorsa da bildirilir', () async {
      await rig.start();
      await rig.hello(helloBytes(version: 9, minCompatible: 9));

      expect(rig.state.connection, DeviceConnectionState.incompatible);
      expect(rig.tts.spoken.any((t) => t.contains('uyumlu değil')), isTrue);
    });
  });
}
