import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/settings/scaled_haptic_port.dart';
import 'package:mobile_app/application/speech/announcement_queue.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_repositories.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/haptic_command.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../fakes/fakes.dart';

/// The "Sesli duyurular" and "Titreşim" switches (E5.1).
void main() {
  Announcement say(String key, {bool always = false}) =>
      Announcement(key: key, text: key, always: always);

  test('speech off: only "always" is spoken, the queue still drains', () async {
    final tts = FakeTts();
    final queue = AnnouncementQueue(tts: tts, speechEnabled: () => false);

    queue
      ..enqueue(say('engel'))
      ..enqueue(say('sos', always: true))
      ..enqueue(say('sonuç'));
    await pumpEventQueue();
    expect(tts.spoken, ['sos']);

    tts.finishCurrent();
    await queue.whenIdle;
    expect(tts.spoken, ['sos']);
  });

  test('vibration off: nothing is sent', () async {
    final haptic = FakeHaptic();
    var on = false;
    final port = ScaledHapticPort(haptic, () => 100, enabled: () => on);
    const command = HapticCommand(
      side: HapticSide.both,
      pattern: HapticPattern.rapid,
      intensity: 200,
      duration: Duration(milliseconds: 100),
    );

    await port.send(command);
    expect(haptic.sent, isEmpty);

    on = true;
    await port.send(command);
    expect(haptic.sent, hasLength(1));
  });

  test('speech off: a Danger (urgent) announcement is still spoken', () async {
    final tts = FakeTts();
    final queue = AnnouncementQueue(tts: tts, speechEnabled: () => false);

    queue
      ..enqueue(const Announcement(key: 'warn', text: 'warn'))
      ..enqueue(
        const Announcement(key: 'danger', text: 'danger', urgent: true),
      );
    await pumpEventQueue();
    expect(tts.spoken, ['danger']);
  });

  test(
    'vibration off: a Danger command is still sent, warning is not',
    () async {
      final haptic = FakeHaptic();
      final port = ScaledHapticPort(haptic, () => 100, enabled: () => false);

      await port.send(
        const HapticCommand(
          side: HapticSide.left,
          pattern: HapticPattern.pulse,
          intensity: 100,
          duration: Duration(milliseconds: 100),
        ),
      );
      expect(haptic.sent, isEmpty);

      await port.send(
        const HapticCommand(
          side: HapticSide.left,
          pattern: HapticPattern.rapid,
          intensity: 100,
          duration: Duration(milliseconds: 100),
          urgent: true,
        ),
      );
      expect(haptic.sent, hasLength(1));
      expect(haptic.sent.single.urgent, isTrue);
    },
  );

  test('both switches and the voice survive a restart', () async {
    sqfliteFfiInit();

    final db = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    final repository = SqliteSettingsRepository(db);

    expect((await repository.load()).speechEnabled, isTrue);

    const off = UserSettings(
      speechEnabled: false,
      vibrationEnabled: false,
      ttsVoice: 'tr-a',
    );

    await repository.save(off);
    expect(await repository.load(), off);
    await db.close();
  });
}
