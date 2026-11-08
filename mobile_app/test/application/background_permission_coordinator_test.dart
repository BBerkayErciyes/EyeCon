import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/background/background_permission_coordinator.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/background_ports.dart';

import '../fakes/fakes.dart';

/// Konuşmayı hemen bitirir ve `log`a yazar: açıklamanın izin isteğinden önce
/// okunduğunu sıralamayla doğrulamak için.
class _LoggingTts extends FakeTts {
  final List<String> log;

  _LoggingTts(this.log);

  @override
  Future<void> speak(String text) {
    spoken.add(text);
    log.add('say:${text.split('.').first}');

    return Future<void>.value();
  }
}

void main() {
  late List<String> log;
  late FakeBackground background;
  late FakeEmergencyCall call;
  late _LoggingTts tts;
  late AnnouncementQueue queue;
  late InMemorySettingsRepository settings;
  late BackgroundPermissionCoordinator coordinator;

  final verified = UserSettings(
    emergencyNumber: '+905551112233',
    emergencyVerifiedAt: DateTime(2026, 1, 1),
  );

  setUp(() {
    log = [];
    background = FakeBackground(log);
    call = FakeEmergencyCall();
    tts = _LoggingTts(log);
    queue = AnnouncementQueue(tts: tts);
    settings = InMemorySettingsRepository();
    coordinator = BackgroundPermissionCoordinator(
      notifications: background,
      call: call,
      settings: settings,
      announcements: queue,
    );
  });

  tearDown(() => queue.dispose());

  test(
    'bildirim izni yoksa önce açıklar, sonra sistem penceresini açar',
    () async {
      await coordinator.ensure(speak: true);

      expect(log.first, startsWith('say:Ekran kapalıyken de çalışabilmek'));
      expect(log[1], 'notification:request');
      expect(tts.spoken, hasLength(1));
    },
  );

  test('izin verilmişse hiçbir şey söylenmez ve istenmez', () async {
    background.notification = NotificationPermission.granted;

    await coordinator.ensure(speak: true);

    expect(log, isEmpty);
    expect(tts.spoken, isEmpty);
  });

  test('izin gerekmiyorsa (Android 12-) sorulmaz', () async {
    background.notification = NotificationPermission.notRequired;

    await coordinator.ensure(speak: true);

    expect(background.requestCount, 0);
  });

  test('reddedilirse bir kez bilgi verilir ve tekrar sorulmaz', () async {
    background.grantOnRequest = false;

    await coordinator.ensure(speak: true);
    await coordinator.ensure(speak: true);
    await pumpEventQueue();

    expect(background.requestCount, 1);
    expect(tts.spoken, hasLength(2));
    expect(tts.spoken.last, contains('Bildirim izni verilmedi'));
  });

  test('TTS yoksa açıklama okunmaz ama izin yine istenir', () async {
    await coordinator.ensure(speak: false);

    expect(tts.spoken, isEmpty);
    expect(background.requestCount, 1);
  });

  group('telefon izni', () {
    setUp(() async {
      background.notification = NotificationPermission.granted;
      await settings.save(verified);
    });

    test('doğrulanmış kişi var ve izin yoksa açıklar sonra ister', () async {
      call.permissionGranted = false;

      await coordinator.ensure(speak: true);

      await pumpEventQueue();

      // Açıklama ilk, ret uyarısı sonra (fake izni vermez).
      expect(tts.spoken.first, contains('telefon izni gerekiyor'));
      expect(call.prepareCount, 1);
      expect(log.first, startsWith('say:Ekran kapalıyken acil durum'));
    });

    test('izin zaten varsa sorulmaz', () async {
      await coordinator.ensure(speak: true);

      expect(call.prepareCount, 0);
      expect(tts.spoken, isEmpty);
    });

    test('doğrulanmış kişi yoksa sorulmaz', () async {
      call.permissionGranted = false;
      await settings.save(const UserSettings());

      await coordinator.ensure(speak: true);

      expect(call.prepareCount, 0);
    });

    test('reddedilirse uyarı verilir', () async {
      call.permissionGranted = false;

      await coordinator.ensure(speak: true);
      await pumpEventQueue();

      expect(tts.spoken.last, contains('Telefon izni verilmedi'));
    });
  });
}
