import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/app_environment.dart';
import 'package:mobile_app/app/providers/dev_providers.dart';
import 'package:mobile_app/app/providers/device_providers.dart';
import 'package:mobile_app/app/providers/device_ui_providers.dart';
import 'package:mobile_app/app/providers/diagnostics_providers.dart';
import 'package:mobile_app/app/providers/metrics_providers.dart';
import 'package:mobile_app/app/providers/mode_providers.dart';
import 'package:mobile_app/app/providers/persistence_providers.dart';
import 'package:mobile_app/app/providers/speech_providers.dart';
import 'package:mobile_app/application/assistant/assistant_controller.dart';
import 'package:mobile_app/application/assistant/assistant_state.dart';
import 'package:mobile_app/application/dev/dataset_recorder.dart';
import 'package:mobile_app/application/device/stream_rate_controller.dart';
import 'package:mobile_app/application/status/device_status_controller.dart';
import 'package:mobile_app/data/local/dataset_file_storage.dart';
import 'package:mobile_app/data/memory/in_memory_repositories.dart';
import 'package:mobile_app/domain/entities/announcement.dart';
import 'package:mobile_app/domain/entities/camera_frame.dart';
import 'package:mobile_app/domain/entities/operating_mode.dart';
import 'package:mobile_app/domain/entities/persistence.dart';
import 'package:mobile_app/domain/ports/dataset_storage_port.dart';
import 'package:mobile_app/domain/ports/device_ports.dart';
import 'package:mobile_app/domain/ports/mode_ports.dart';
import 'package:path/path.dart' as p;

import '../../fakes/fakes.dart';
import '../../support/test_container.dart';

class _Storage implements DatasetStoragePort, DatasetSession {
  final Map<String, Uint8List> files = {};
  int sessions = 0;
  int? free = 10 * kDatasetMinFreeBytes;
  bool failWrites = false;

  /// When set, a write ends only when this completes.
  Completer<void>? gate;

  @override
  Future<DatasetSession> createSession(DateTime startedAt) async {
    sessions++;
    return this;
  }

  @override
  String get path => '/files/eyecon_dataset/s$sessions';

  @override
  Future<int?> freeBytes() async => free;

  @override
  Future<void> writeFrame(String fileName, Uint8List bytes) async {
    await gate?.future;
    if (failWrites) throw const FileSystemException('full');
    files[fileName] = bytes;
  }
}

class _Modes implements ModePort {
  final StreamController<ModeState> controller =
      StreamController<ModeState>.broadcast();
  final List<OperatingMode> requested = [];
  bool accept = true;

  @override
  ModeState state = _active(OperatingMode.saver);

  void emit(ModeState next) {
    state = next;
    controller.add(next);
  }

  @override
  Stream<ModeState> get states => controller.stream;

  @override
  Future<bool> setMode(OperatingMode mode) async {
    requested.add(mode);
    if (!accept) return false;
    emit(_active(mode));
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ModeState _active(
  OperatingMode mode, {
  ModeCause cause = ModeCause.phone,
  OperatingMode? effective,
}) => ModeState(
  userMode: mode,
  effective: effective ?? mode,
  power: PowerState.active,
  cause: cause,
);

class _Assistant extends AssistantController {
  @override
  AssistantState build() => const AssistantState(phase: AssistantPhase.running);

  void phase(AssistantPhase next) => state = AssistantState(phase: next);
}

class _Status extends DeviceStatusController {
  @override
  DeviceStatusState build() => const DeviceStatusState(chipTempC: 60);

  void die(int? value) => state = DeviceStatusState(chipTempC: value);
}

void main() {
  late _Storage storage;
  late _Modes modes;
  late FakeConnection connection;
  late FakeTts tts;
  late InMemorySettingsRepository settings;
  late StreamController<CameraFrame> frames;
  late DateTime now;
  late int sequence;
  late bool developer;

  setUp(() {
    storage = _Storage();
    modes = _Modes();
    connection = FakeConnection();
    tts = FakeTts();
    settings = InMemorySettingsRepository();
    frames = StreamController<CameraFrame>.broadcast(sync: true);
    now = DateTime(2026, 12, 26, 19, 30, 5);
    sequence = 0;
    developer = true;
  });

  ProviderContainer make({AppEnvironment env = AppEnvironment.device}) {
    final container = makeContainer(
      overrides: [
        appEnvironmentProvider.overrideWithValue(env),
        developerOptionsVisibleProvider.overrideWithValue(developer),
        datasetStorageProvider.overrideWithValue(storage),
        modePortProvider.overrideWithValue(modes),
        deviceConnectionProvider.overrideWithValue(connection),
        deviceFrameStreamProvider.overrideWithValue(frames.stream),
        settingsRepositoryProvider.overrideWithValue(settings),
        ttsProvider.overrideWithValue(tts),
        diagnosticsClockProvider.overrideWithValue(() => now),
        metricsLogProvider.overrideWithValue((_) {}),
        assistantControllerProvider.overrideWith(_Assistant.new),
        deviceStatusControllerProvider.overrideWith(_Status.new),
      ],
    );

    return container;
  }

  DatasetRecorder recorder(ProviderContainer c) =>
      c.read(datasetRecorderProvider.notifier);
  DatasetRecorderState state(ProviderContainer c) =>
      c.read(datasetRecorderProvider);
  int fps(ProviderContainer c) => c.read(requestedStreamFpsProvider);
  _Status status(ProviderContainer c) =>
      c.read(deviceStatusControllerProvider.notifier) as _Status;

  CameraFrame frame({Uint8List? bytes, int? requestId, bool burst = false}) =>
      CameraFrame(
        sequence: sequence++,
        receivedAt: now,
        jpegBytes:
            bytes ?? Uint8List.fromList([0xff, 0xd8, sequence, 0xff, 0xd9]),
        width: 640,
        height: 480,
        requestId: requestId,
        saverBurst: burst,
      );

  /// A 5 fps stream for [seconds].
  Future<void> stream(int seconds) async {
    for (var i = 0; i < seconds * 5; i++) {
      frames.add(frame());
      await pumpEventQueue();
      now = now.add(const Duration(milliseconds: 200));
    }
  }

  group('pacer', () {
    test('5 fps in: two images per second on average, gaps 0.4-0.6 s', () {
      final pacer = FramePacer(kDatasetInterval);
      final taken = <int>[
        for (var ms = 0; ms < 60000; ms += 200)
          if (pacer.take(now.add(Duration(milliseconds: ms)))) ms,
      ];
      final gaps = [
        for (var i = 1; i < taken.length; i++) taken[i] - taken[i - 1],
      ];

      expect(taken, hasLength(120));
      expect(gaps, everyElement(inInclusiveRange(400, 600)));
    });

    test('after a pause it does not catch up with a burst', () {
      final pacer = FramePacer(kDatasetInterval);

      expect(pacer.take(now), isTrue);

      final later = now.add(const Duration(seconds: 30));

      expect(pacer.take(later), isTrue);
      expect(pacer.take(later.add(const Duration(milliseconds: 200))), isFalse);
    });

    test('a phone clock set back does not stop the recording', () {
      final pacer = FramePacer(kDatasetInterval);

      expect(pacer.take(now), isTrue);
      expect(pacer.take(now.subtract(const Duration(hours: 1))), isTrue);
    });
  });

  test('off by default: frames are never saved without the switch', () async {
    final c = make();

    expect(state(c).recording, isFalse);
    await stream(3);

    expect(storage.sessions, 0);
    expect(storage.files, isEmpty);
    expect(modes.requested, isEmpty);
    expect(fps(c), kDefaultStreamFps);
  });

  test('saves the received bytes unchanged, 2 per second, in Full', () async {
    final c = make();

    await recorder(c).start();
    expect(state(c).recording, isTrue);
    expect(modes.state.effective, OperatingMode.full);
    expect(fps(c), kDatasetStreamFps);

    final bytes = Uint8List.fromList([0xff, 0xd8, 9, 9, 9, 0xff, 0xd9]);

    frames.add(frame(bytes: bytes));
    await pumpEventQueue();

    expect(storage.files.keys.single, 'frame_20261226-193005-000_0.jpg');
    expect(identical(storage.files.values.single, bytes), isTrue);

    now = now.add(const Duration(seconds: 1));
    await stream(10);
    expect(state(c).saved, 21);
    expect(storage.files, hasLength(21));
  });

  test('capture and Saver burst frames are not mixed in', () async {
    final c = make();

    await recorder(c).start();
    frames.add(frame(requestId: 4));
    frames.add(frame(burst: true));
    await pumpEventQueue();

    expect(storage.files, isEmpty);
  });

  test('Stop: previous mode and rate come back, nothing more saved', () async {
    final c = make();

    c.read(requestedStreamFpsProvider.notifier).state = 10;
    await recorder(c).start();
    await stream(2);
    final saved = state(c).saved;

    await recorder(c).stop();
    await stream(2);

    expect(state(c).recording, isFalse);
    expect(state(c).busy, isFalse);
    expect(state(c).stop, DatasetStop.user);
    expect(storage.files, hasLength(saved));
    expect(modes.requested, [OperatingMode.full, OperatingMode.saver]);
    expect((await settings.load()).lastUserMode, OperatingMode.saver);
    expect(fps(c), 10);
    expect(tts.spoken, isEmpty);
  });

  test('already in Full: the mode is not touched', () async {
    modes.state = _active(OperatingMode.full);
    final c = make();

    await recorder(c).start();
    await recorder(c).stop();

    expect(modes.requested, isEmpty);
    expect(fps(c), kDefaultStreamFps);
  });

  test('every session gets a new folder and starts counting at 0', () async {
    final c = make();

    await recorder(c).start();
    await stream(1);
    final first = state(c).folder;
    await recorder(c).stop();
    await recorder(c).start();

    expect(storage.sessions, 2);
    expect(state(c).folder, isNot(first));
    expect(state(c).saved, 0);
  });

  test('a write still running when recording ends is counted', () async {
    final c = make();

    await recorder(c).start();
    storage.gate = Completer<void>();
    frames.add(frame());
    final stopping = recorder(c).stop();
    await pumpEventQueue();
    expect(state(c).busy, isTrue);

    storage.gate!.complete();
    await stopping;

    expect(state(c).saved, 1);
    expect(state(c).busy, isFalse);
  });

  group('automatic stop', () {
    test('die 67 goes on, 68 stops and says so', () async {
      final c = make();

      await recorder(c).start();
      status(c).die(67);
      await pumpEventQueue();
      expect(state(c).recording, isTrue);

      status(c).die(68);
      await pumpEventQueue();

      expect(state(c).recording, isFalse);
      expect(state(c).stop, DatasetStop.hot);
      expect(tts.spoken.single, startsWith('Gözlük ısındı. Veri kaydı durdu.'));
      expect(modes.state.userMode, OperatingMode.saver);
      expect(fps(c), kDefaultStreamFps);
    });

    test('spoken also when the user turned announcements off', () async {
      await settings.save(const UserSettings(speechEnabled: false));
      final c = make();

      await recorder(c).start();
      status(c).die(70);
      await pumpEventQueue();

      expect(tts.spoken, hasLength(1));
    });

    test('cut by an obstacle warning: said again after it', () async {
      final c = make();

      await recorder(c).start();
      status(c).die(68);
      await pumpEventQueue();
      c
          .read(announcementQueueProvider)
          .enqueue(
            const Announcement(
              key: 'left:chair',
              text: 'Solda sandalye.',
              priority: AnnouncementPriority.critical,
            ),
          );
      await pumpEventQueue();
      tts.finishCurrent();
      await pumpEventQueue();

      expect(tts.spoken, hasLength(3));
      expect(tts.spoken[1], 'Solda sandalye.');
      expect(tts.spoken[2], tts.spoken[0]);
    });

    test('low storage: checked every 5 s, spoken', () {
      fakeAsync((async) {
        final c = make();

        unawaited(recorder(c).start());
        async.flushMicrotasks();
        expect(state(c).recording, isTrue);

        storage.free = kDatasetMinFreeBytes - 1;
        async.elapse(kDatasetCheckEvery);

        expect(state(c).stop, DatasetStop.storageLow);
        expect(state(c).recording, isFalse);
        expect(tts.spoken.single, contains('yer azaldı'));
      });
    });

    test('a failed write stops the recording and is spoken', () async {
      final c = make();

      await recorder(c).start();
      storage.failWrites = true;
      await stream(1);

      expect(state(c).stop, DatasetStop.storageError);
      expect(state(c).saved, 0);
      expect(tts.spoken.single, contains('yazılamadı'));
    });

    test('the user leaves Full: stops, the new mode is kept', () async {
      final c = make();

      await recorder(c).start();
      modes.emit(_active(OperatingMode.home, cause: ModeCause.button));
      await pumpEventQueue();

      expect(state(c).stop, DatasetStop.modeChanged);
      expect(modes.requested, [OperatingMode.full]);
      expect(modes.state.userMode, OperatingMode.home);
      expect(fps(c), kDefaultStreamFps);
      expect(tts.spoken, hasLength(1));
    });

    test('the assistant is stopped: recording ends too', () async {
      final c = make();

      await recorder(c).start();
      (c.read(assistantControllerProvider.notifier) as _Assistant).phase(
        AssistantPhase.stopping,
      );
      await pumpEventQueue();

      expect(state(c).stop, DatasetStop.assistantStopped);
      expect(modes.requested.last, OperatingMode.saver);
      expect(fps(c), kDefaultStreamFps);
    });
  });

  test('a lost link pauses; the same session goes on afterwards', () async {
    final c = make();

    await recorder(c).start();
    await stream(1);
    final before = state(c).saved;

    status(c).die(null);
    connection.emit(DeviceConnectionState.listening);
    modes.emit(
      const ModeState(userMode: OperatingMode.full, cause: ModeCause.sync),
    );
    await pumpEventQueue();
    now = now.add(const Duration(minutes: 2));

    connection.emit(DeviceConnectionState.connected);
    // Rebooted glasses come up in Saver; the app brings Full back.
    modes.emit(_active(OperatingMode.saver, cause: ModeCause.boot));
    modes.emit(_active(OperatingMode.full));
    await stream(1);

    expect(state(c).recording, isTrue);
    expect(state(c).saved, greaterThan(before));
    expect(storage.sessions, 1);
  });

  test(
    'stopped without a link: old mode saved, sent once it is back',
    () async {
      final c = make();

      await recorder(c).start();
      modes.accept = false;
      connection.emit(DeviceConnectionState.listening);
      await recorder(c).stop();

      expect((await settings.load()).lastUserMode, OperatingMode.saver);
      expect(fps(c), kDefaultStreamFps);

      modes.accept = true;
      modes.emit(_active(OperatingMode.full, cause: ModeCause.sync));
      await pumpEventQueue();

      expect(modes.state.userMode, OperatingMode.saver);
    },
  );

  test('connected but no frames for 10 s: said once', () {
    fakeAsync((async) {
      final c = make();

      unawaited(recorder(c).start());
      async.flushMicrotasks();

      for (var i = 0; i < 6; i++) {
        now = now.add(kDatasetCheckEvery);
        async.elapse(kDatasetCheckEvery);
        tts.finishCurrent();
        async.flushMicrotasks();
      }

      expect(state(c).recording, isTrue);
      expect(tts.spoken.single, contains('görüntü gelmiyor'));
      unawaited(recorder(c).stop());
      async.flushMicrotasks();
    });
  });

  group('refused', () {
    Future<DatasetRecorderState> tryStart(ProviderContainer c) async {
      await recorder(c).start();
      await pumpEventQueue();
      expect(state(c).recording, isFalse);
      expect(state(c).busy, isFalse);
      expect(fps(c), kDefaultStreamFps);

      return state(c);
    }

    test(
      'outside developer mode or the glasses build: nothing at all',
      () async {
        developer = false;
        expect((await tryStart(make())).stop, isNull);

        developer = true;
        expect((await tryStart(make(env: AppEnvironment.phone))).stop, isNull);
        expect(storage.sessions, 0);
      },
    );

    test('no link, no temperature, too hot, no space, Full refused', () async {
      connection.state = DeviceConnectionState.listening;
      expect((await tryStart(make())).stop, DatasetStop.notConnected);
      connection.state = DeviceConnectionState.connected;

      var c = make();
      status(c).die(null);
      expect((await tryStart(c)).stop, DatasetStop.dieUnknown);

      c = make();
      status(c).die(68);
      expect((await tryStart(c)).stop, DatasetStop.hot);

      storage.free = 0;
      expect((await tryStart(make())).stop, DatasetStop.storageLow);
      storage.free = null;
      expect((await tryStart(make())).stop, DatasetStop.storageError);
      storage.free = 10 * kDatasetMinFreeBytes;
      expect(modes.requested, isEmpty);

      modes.accept = false;
      expect((await tryStart(make())).stop, DatasetStop.modeRefused);
    });
  });

  group('file storage', () {
    late Directory base;

    TestWidgetsFlutterBinding.ensureInitialized();

    setUp(() => base = Directory.systemTemp.createTempSync('dataset'));
    tearDown(() => base.deleteSync(recursive: true));

    test('new folder per session, bytes identical, no leftovers', () async {
      final files = DatasetFileStorage(base: () async => base);
      final a = await files.createSession(now);
      final b = await files.createSession(now);
      final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 256));

      expect(
        p.relative(a.path, from: base.path),
        p.join('eyecon_dataset', '20261226_193005'),
      );
      expect(p.basename(b.path), '20261226_193005_2');

      await a.writeFrame('x.jpg', bytes);

      expect(File(p.join(a.path, 'x.jpg')).readAsBytesSync(), bytes);
      expect(Directory(a.path).listSync(), hasLength(1));
      expect(Directory(b.path).listSync(), isEmpty);
    });

    test('a write that cannot happen throws', () async {
      final session = await DatasetFileStorage(
        base: () async => base,
      ).createSession(now);

      Directory(session.path).deleteSync();

      await expectLater(
        session.writeFrame('x.jpg', Uint8List(3)),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('no external storage: no fallback', () async {
      await expectLater(
        DatasetFileStorage(base: () async => null).createSession(now),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('free space comes from the platform; none -> null', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final session = await DatasetFileStorage(
        base: () async => base,
      ).createSession(now);

      expect(await session.freeBytes(), isNull);

      messenger.setMockMethodCallHandler(DatasetFileStorage.defaultChannel, (
        MethodCall call,
      ) async {
        expect(call.method, 'freeBytes');
        expect((call.arguments as Map)['path'], session.path);
        return 123456789012;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          DatasetFileStorage.defaultChannel,
          null,
        ),
      );

      expect(await session.freeBytes(), 123456789012);
    });

    test('the image folder is excluded from every Android backup', () {
      const res = 'android/app/src/main/res/xml';
      const rule =
          '<exclude domain="external" path="${DatasetFileStorage.folderName}" />';
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('fullBackupContent="@xml/backup_rules"'));
      expect(
        manifest,
        contains('dataExtractionRules="@xml/data_extraction_rules"'),
      );
      expect(File('$res/backup_rules.xml').readAsStringSync(), contains(rule));
      expect(
        rule.allMatches(
          File('$res/data_extraction_rules.xml').readAsStringSync(),
        ),
        hasLength(2),
      );
    });
  });
}
