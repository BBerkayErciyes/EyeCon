import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/dev_providers.dart';
import '../../app/providers/device_providers.dart';
import '../../app/providers/device_ui_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/metrics_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/camera_frame.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/localization/app_language.dart';
import '../../domain/ports/dataset_storage_port.dart';
import '../../domain/ports/device_ports.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_state.dart';
import '../device/stream_rate_controller.dart';
import '../settings/user_settings_controller.dart';
import '../speech/announcement_keys.dart';
import '../status/device_status_controller.dart';

/// One image is saved per this interval (on average, see [FramePacer]).
const Duration kDatasetInterval = Duration(milliseconds: 500);

/// Stream rate requested while recording: enough for [kDatasetInterval], little heat.
const int kDatasetStreamFps = 5;

/// Recording ends here, below the 70 C at which the glasses switch their motors off until
/// a restart (`kTripTempC` in glasses_v2_bridge/src/main.cpp).
const int kDatasetMaxDieC = 68;

/// Recording ends when less than this is free, so the phone itself never runs full.
const int kDatasetMinFreeBytes = 500 * 1024 * 1024;

/// How often free space and the frame flow are checked while recording.
const Duration kDatasetCheckEvery = Duration(seconds: 5);

/// Connected but no image saved for this long: the user is told once (locked screen).
const Duration kDatasetNoFrameAfter = Duration(seconds: 10);

enum DatasetStop {
  user,

  // Automatic, spoken.
  hot,
  storageLow,
  storageError,
  modeChanged,

  /// The assistant (and with it the glasses link) was stopped; shown only.
  assistantStopped,

  // Refused to start, shown only.
  notConnected,
  dieUnknown,
  modeRefused,
}

class DatasetRecorderState {
  final bool recording;

  /// Starting or stopping: the switch is disabled meanwhile.
  final bool busy;

  /// Images written in the current (or last) session.
  final int saved;

  /// Folder of the current (or last) session.
  final String? folder;

  /// Why the last session ended or could not start; `null` while recording.
  final DatasetStop? stop;

  const DatasetRecorderState({
    this.recording = false,
    this.busy = false,
    this.saved = 0,
    this.folder,
    this.stop,
  });
}

/// Picks frames on a fixed time grid: with 5 fps input and a 0.5 s interval the gaps alternate
/// between 0.4 and 0.6 s and average 0.5 s. (Waiting 0.5 s after each saved frame would give
/// 0.6 s.) After a pause it starts a new grid instead of catching up.
class FramePacer {
  final Duration interval;
  DateTime? _due;

  FramePacer(this.interval);

  bool take(DateTime at) {
    final due = _due;

    // A due time more than one interval ahead means the phone clock was set back.
    if (due != null && at.isBefore(due) && due.difference(at) <= interval) {
      return false;
    }

    final next = (due ?? at).add(interval);
    final onGrid = next.isAfter(at) && next.difference(at) <= interval;

    _due = onGrid ? next : at.add(interval);

    return true;
  }
}

/// `frame_20261226-193005-123_42.jpg`: receive time and the glasses' frame number. Pure; tested.
String datasetFrameName(CameraFrame frame) {
  final t = frame.receivedAt;

  String pad(int v, [int width = 2]) => v.toString().padLeft(width, '0');

  return 'frame_${t.year}${pad(t.month)}${pad(t.day)}-'
      '${pad(t.hour)}${pad(t.minute)}${pad(t.second)}-'
      '${pad(t.millisecond, 3)}_${frame.sequence}.jpg';
}

/// Developer-only "Record dataset": saves the glasses' JPEG bytes unchanged, about one image
/// every [kDatasetInterval], into a new folder per session.
///
/// Off by default and in memory only: a restart never resumes a recording. Runs on its own
/// subscriptions next to the assistant (whose foreground service keeps it alive with the screen
/// locked); nothing on the warning or SOS path waits for it. Images are never uploaded and
/// never logged.
class DatasetRecorder extends Notifier<DatasetRecorderState> {
  DatasetSession? _session;
  FramePacer _pacer = FramePacer(kDatasetInterval);
  Future<void>? _write;
  Timer? _checks;
  DateTime? _lastSaved;
  bool _toldNoFrames = false;

  int? _previousFps;

  /// User mode to go back to; `null` when recording did not change it.
  OperatingMode? _previousMode;

  /// Set while the glasses could not be told to leave Full (no link at the end of a
  /// recording); see [_retryRestore].
  OperatingMode? _pendingMode;
  StreamSubscription<ModeState>? _pendingModes;

  bool _alive = true;

  StreamSubscription<Announcement>? _cut;
  int _repeats = 0;

  StreamSubscription<CameraFrame>? _frames;
  StreamSubscription<ModeState>? _modes;
  final List<ProviderSubscription<Object?>> _watches = [];

  @override
  DatasetRecorderState build() {
    _alive = true;
    ref.onDispose(() {
      _alive = false;
      _detach();
      _clearPending();
      unawaited(_cut?.cancel());
      _cut = null;
    });

    return const DatasetRecorderState();
  }

  Future<void> start() async {
    if (state.recording || state.busy) return;
    if (ref.read(appEnvironmentProvider) != AppEnvironment.device ||
        !ref.read(developerOptionsVisibleProvider)) {
      return;
    }

    final refused = _refusal();

    if (refused != null) {
      state = DatasetRecorderState(stop: refused);
      if (refused == DatasetStop.hot) _announceStop(refused);
      return;
    }

    state = const DatasetRecorderState(busy: true);

    final DatasetSession session;

    try {
      session = await ref
          .read(datasetStorageProvider)
          .createSession(ref.read(diagnosticsClockProvider)());
    } catch (_) {
      state = const DatasetRecorderState(stop: DatasetStop.storageError);
      return;
    }

    final storage = await _storageProblem(session);

    if (storage != null) {
      state = DatasetRecorderState(stop: storage);
      _announceStop(storage);
      return;
    }

    // Before Full starts, so the stream never runs faster than needed.
    _previousFps = ref.read(requestedStreamFpsProvider);
    ref.read(requestedStreamFpsProvider.notifier).state = kDatasetStreamFps;

    final mode = ref.read(modePortProvider).state;

    _previousMode = _pendingMode;
    _clearPending();

    // Only Full streams frames.
    if (mode.effective != OperatingMode.full) {
      _previousMode = mode.userMode;

      final accepted = await ref
          .read(userSettingsControllerProvider.notifier)
          .selectMode(OperatingMode.full);

      if (!accepted ||
          ref.read(modePortProvider).state.effective != OperatingMode.full) {
        await _restore();
        state = const DatasetRecorderState(stop: DatasetStop.modeRefused);
        return;
      }
    }

    // Things may have changed while waiting for the storage and the glasses.
    final refusedNow = _refusal();

    if (refusedNow != null) {
      await _restore();
      state = DatasetRecorderState(stop: refusedNow);
      if (refusedNow == DatasetStop.hot) _announceStop(refusedNow);
      return;
    }

    _session = session;
    _pacer = FramePacer(kDatasetInterval);
    _lastSaved = ref.read(diagnosticsClockProvider)();
    _toldNoFrames = false;
    state = DatasetRecorderState(recording: true, folder: session.path);
    _attach();
    _log('basladi');
  }

  /// The Stop button and the switch.
  Future<void> stop() => _stop(DatasetStop.user);

  DatasetStop? _refusal() {
    if (ref.read(assistantControllerProvider).phase != AssistantPhase.running ||
        ref.read(deviceConnectionProvider).state !=
            DeviceConnectionState.connected) {
      return DatasetStop.notConnected;
    }

    final die = ref.read(deviceStatusControllerProvider).chipTempC;

    // Without a reading the temperature stop could never act.
    if (die == null) return DatasetStop.dieUnknown;

    return die >= kDatasetMaxDieC ? DatasetStop.hot : null;
  }

  Future<DatasetStop?> _storageProblem(DatasetSession session) async {
    final free = await session.freeBytes();

    if (free == null) return DatasetStop.storageError;

    return free < kDatasetMinFreeBytes ? DatasetStop.storageLow : null;
  }

  void _attach() {
    _frames = ref.read(deviceFrameStreamProvider).listen(_onFrame);
    _modes = ref.read(modePortProvider).states.listen(_onMode);
    _watches
      ..add(
        ref.listen<int?>(
          deviceStatusControllerProvider.select((s) => s.chipTempC),
          (_, die) {
            if (die != null && die >= kDatasetMaxDieC) {
              unawaited(_stop(DatasetStop.hot));
            }
          },
        ),
      )
      ..add(
        ref.listen<AssistantPhase>(
          assistantControllerProvider.select((s) => s.phase),
          (_, phase) {
            if (phase != AssistantPhase.running) {
              unawaited(_stop(DatasetStop.assistantStopped));
            }
          },
        ),
      )
      // Developer options switched off: the Stop button would be out of reach.
      ..add(
        ref.listen<bool>(developerOptionsVisibleProvider, (_, visible) {
          if (!visible) unawaited(_stop(DatasetStop.user));
        }),
      );
    _checks = Timer.periodic(kDatasetCheckEvery, (_) => unawaited(_check()));
  }

  void _detach() {
    unawaited(_frames?.cancel());
    unawaited(_modes?.cancel());
    _checks?.cancel();

    for (final watch in _watches) {
      watch.close();
    }

    _frames = null;
    _modes = null;
    _checks = null;
    _watches.clear();
  }

  void _onFrame(CameraFrame frame) {
    final session = _session;

    if (session == null || !state.recording) return;

    // Stream frames only: captures for reading (up to 1600x1200) and Saver bursts would mix
    // other sizes and triggers into the set.
    if (frame.requestId != null || frame.saverBurst) return;

    // Storage slower than the stream: skip this frame, the next one is 0.2 s away.
    if (_write != null || !_pacer.take(frame.receivedAt)) return;

    _write = _save(session, frame).whenComplete(() => _write = null);
  }

  Future<void> _save(DatasetSession session, CameraFrame frame) async {
    try {
      await session.writeFrame(datasetFrameName(frame), frame.jpegBytes);
    } catch (_) {
      unawaited(_stop(DatasetStop.storageError));
      return;
    }

    if (!_alive) return;

    _lastSaved = ref.read(diagnosticsClockProvider)();
    _toldNoFrames = false;

    final s = state;

    // Also counts the write that was still running when recording ended.
    state = DatasetRecorderState(
      recording: s.recording,
      busy: s.busy,
      saved: s.saved + 1,
      folder: s.folder,
      stop: s.stop,
    );
  }

  /// Left Full: the user chose another mode (kept as is), or the battery is low. Without a
  /// link (`grace`) recording waits; after a reboot of the glasses (`boot`) the app itself
  /// brings Full back (`ModeObserver`).
  void _onMode(ModeState mode) {
    if (mode.power == PowerState.grace ||
        mode.cause == ModeCause.boot ||
        mode.effective == OperatingMode.full) {
      return;
    }

    if (mode.userMode != OperatingMode.full) _previousMode = null;

    unawaited(_stop(DatasetStop.modeChanged));
  }

  Future<void> _check() async {
    final session = _session;

    if (session == null || !state.recording) return;

    final problem = await _storageProblem(session);

    if (!_alive || !state.recording || !identical(session, _session)) return;

    if (problem != null) {
      await _stop(problem);
      return;
    }

    final now = ref.read(diagnosticsClockProvider)();

    // A lost link is announced by the assistant already; the wait starts when it is back.
    if (ref.read(deviceConnectionProvider).state !=
        DeviceConnectionState.connected) {
      _lastSaved = now;
      return;
    }

    final last = _lastSaved;

    if (_toldNoFrames ||
        last == null ||
        now.difference(last) < kDatasetNoFrameAfter) {
      return;
    }

    _toldNoFrames = true;
    _say(
      tr(
        'Veri kaydı açık ama gözlükten görüntü gelmiyor.',
        'Dataset recording is on, but no images are coming from the glasses.',
      ),
    );
  }

  Future<void> _stop(DatasetStop reason) async {
    if (!state.recording) return;

    final folder = state.folder;

    state = DatasetRecorderState(
      busy: true,
      saved: state.saved,
      folder: folder,
      stop: reason,
    );
    _detach();
    _session = null;
    _announceStop(reason);

    await _restore();
    await _write;

    if (!_alive) return;

    _log('durdu neden=${reason.name} kare=${state.saved}');
    state = DatasetRecorderState(
      saved: state.saved,
      folder: folder,
      stop: reason,
    );
  }

  /// Gives back the mode and the stream rate from before the recording. The mode goes first, so
  /// Full never runs at the higher rate in between.
  Future<void> _restore() async {
    final mode = _previousMode;
    final fps = _previousFps;

    _previousMode = null;
    _previousFps = null;

    try {
      if (mode != null) {
        final told = await ref
            .read(userSettingsControllerProvider.notifier)
            .restoreMode(mode);

        if (!told && _alive) _retryRestore(mode);
      }
    } finally {
      // A rate the developer picked during the recording is kept.
      if (_alive &&
          fps != null &&
          ref.read(requestedStreamFpsProvider) == kDatasetStreamFps) {
        ref.read(requestedStreamFpsProvider.notifier).state = fps;
      }
    }
  }

  /// The glasses were out of reach: they may still be in Full when they come back. One more
  /// try then. If they report another mode (rebooted, or a button was used) nothing is sent;
  /// after a reboot `ModeObserver` restores the saved mode, which is already the old one.
  void _retryRestore(OperatingMode mode) {
    _clearPending();
    _pendingMode = mode;
    _pendingModes = ref.read(modePortProvider).states.listen((state) {
      if (state.power != PowerState.active) return;

      _clearPending();

      if (state.userMode == OperatingMode.full) {
        unawaited(
          ref.read(userSettingsControllerProvider.notifier).restoreMode(mode),
        );
      }
    });
  }

  void _clearPending() {
    unawaited(_pendingModes?.cancel());
    _pendingModes = null;
    _pendingMode = null;
  }

  void _announceStop(DatasetStop reason) {
    final text = switch (reason) {
      DatasetStop.hot => tr(
        'Gözlük ısındı. Veri kaydı durdu. Gözlüğü kapatıp soğumasını bekleyin.',
        'The glasses are hot. Dataset recording stopped. Turn the glasses off and let them cool.',
      ),
      DatasetStop.storageLow => tr(
        'Telefonda yer azaldı. Veri kaydı durdu.',
        'Phone storage is low. Dataset recording stopped.',
      ),
      DatasetStop.storageError => tr(
        'Görüntü dosyaya yazılamadı. Veri kaydı durdu.',
        'An image could not be written. Dataset recording stopped.',
      ),
      DatasetStop.modeChanged => tr(
        'Tam moddan çıkıldı. Veri kaydı durdu.',
        'Full mode ended. Dataset recording stopped.',
      ),
      _ => null,
    };

    if (text != null) _say(text);
  }

  /// `exclusive`: waits its turn behind obstacle warnings without going stale. Only `high`:
  /// it never cuts a critical warning or an SOS sentence. One of those may cut it; it is then
  /// said again (at most three times).
  void _say(String text) {
    _repeats = 3;
    _cut ??= ref.read(announcementQueueProvider).interrupted.listen((cut) {
      if (cut.key.startsWith('$_speechKey:') && _repeats-- > 0) {
        _enqueue(cut.text);
      }
    });
    _enqueue(text);
  }

  static const String _speechKey = 'dataset';

  void _enqueue(String text) => ref
      .read(announcementQueueProvider)
      .enqueue(
        Announcement(
          key: AnnouncementKeyFactory.shared.next(_speechKey),
          text: text,
          priority: AnnouncementPriority.high,
          exclusive: true,
          always: true,
        ),
      );

  /// Counts and fixed words only.
  void _log(String what) => ref.read(metricsLogProvider)('[DATASET] $what');
}

final NotifierProvider<DatasetRecorder, DatasetRecorderState>
datasetRecorderProvider =
    NotifierProvider<DatasetRecorder, DatasetRecorderState>(
      DatasetRecorder.new,
    );
