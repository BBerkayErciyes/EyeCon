import 'dart:async';

import '../../domain/entities/announcement.dart';
import '../../domain/entities/failure.dart';
import '../../domain/localization/app_language.dart';

/// Single place that decides what the user hears about a failure.
///
/// Rules: at most one announcement per component per [window]; an unavailable
/// component is announced once and then stays in [unavailable] (status card)
/// until [recovered], which announces "working again" once. Announcement texts
/// are fixed Turkish sentences: error details never reach TTS, the event log or
/// diagnostics.
class FailureReporter {
  /// Minimum time between two announcements for the same component.
  final Duration window;

  final DateTime Function() _clock;
  final void Function(Announcement) _announce;
  final void Function(FailureComponent, FailureKind)? _record;
  final bool Function() _glassesConnected;

  final Map<FailureComponent, DateTime> _lastAnnounced = {};
  final Set<FailureComponent> _unavailable = {};
  final Map<FailureComponent, int> counts = {};
  final StreamController<Set<FailureComponent>> _changes =
      StreamController<Set<FailureComponent>>.broadcast();

  FailureReporter({
    required void Function(Announcement) announce,
    void Function(FailureComponent, FailureKind)? record,
    DateTime Function()? clock,
    bool Function()? glassesConnected,
    this.window = const Duration(seconds: 30),
  }) : _announce = announce,
       _record = record,
       _glassesConnected = glassesConnected ?? (() => false),
       _clock = clock ?? DateTime.now;

  /// Components currently unusable (for the status card).
  Set<FailureComponent> get unavailable => Set.unmodifiable(_unavailable);

  Stream<Set<FailureComponent>> get changes => _changes.stream;

  static Map<FailureComponent, String> get unavailableText => {
    FailureComponent.detector: tr(
      'Nesne tanıma çalışmıyor.',
      'Object recognition is not working.',
    ),
    FailureComponent.ocr: tr(
      'Metin okuma çalışmıyor.',
      'Text reading is not working.',
    ),
    FailureComponent.tts: tr(
      'Sesli uyarılar çalışmıyor.',
      'Spoken warnings are not working.',
    ),
    FailureComponent.database: tr(
      'Kayıtlar açılamadı. Ayarlar varsayılan değerlerle çalışıyor.',
      'Saved data could not be opened. Settings use default values.',
    ),
    FailureComponent.camera: tr(
      'Kamera görüntüsü alınamıyor.',
      'Cannot get the camera image.',
    ),
    FailureComponent.unexpected: tr(
      'Beklenmeyen bir sorun oluştu.',
      'An unexpected problem occurred.',
    ),
  };

  /// Appended only while the glasses are really connected: the sentence is
  /// true only if the glasses' sensors/vibration are available.
  static Map<FailureComponent, String> get glassesSuffix => {
    FailureComponent.detector: tr(
      ' Mesafe sensörü uyarıları sürüyor.',
      ' Distance sensor warnings continue.',
    ),
    FailureComponent.tts: tr(' Titreşim sürüyor.', ' Vibration continues.'),
  };

  /// Announcement text for [component]; [glasses] adds the glasses-only tail.
  static String unavailableMessage(
    FailureComponent component, {
    required bool glasses,
  }) =>
      unavailableText[component]! +
      (glasses ? glassesSuffix[component] ?? '' : '');

  static Map<FailureComponent, String> get recoveredText => {
    FailureComponent.detector: tr(
      'Nesne tanıma tekrar çalışıyor.',
      'Object recognition is working again.',
    ),
    FailureComponent.ocr: tr(
      'Metin okuma tekrar çalışıyor.',
      'Text reading is working again.',
    ),
    FailureComponent.tts: tr(
      'Sesli uyarılar tekrar çalışıyor.',
      'Spoken warnings are working again.',
    ),
    FailureComponent.database: tr(
      'Kayıtlar tekrar çalışıyor.',
      'Saved data is working again.',
    ),
    FailureComponent.camera: tr(
      'Kamera tekrar çalışıyor.',
      'The camera is working again.',
    ),
    FailureComponent.unexpected: tr(
      'Uygulama tekrar çalışıyor.',
      'The app is working again.',
    ),
  };

  void report(FailureComponent component, FailureKind kind) {
    counts[component] = (counts[component] ?? 0) + 1;

    final now = _clock();
    final last = _lastAnnounced[component];
    final fresh = last == null || now.difference(last) >= window;

    if (kind == FailureKind.recoverable) {
      // Counted only; a single failed request is not worth interrupting for.
      return;
    }

    // Unexpected errors have no "recovered" moment: rate-limit only.
    if (component != FailureComponent.unexpected) {
      if (!_unavailable.add(component)) return; // already announced

      _emit();
    }

    if (!fresh) return; // flapping component: stay within the window

    _lastAnnounced[component] = now;
    _safe(() => _record?.call(component, kind));
    _announce(
      Announcement(
        key: 'failure:${component.name}',
        text: unavailableMessage(component, glasses: _glassesConnected()),
        priority: AnnouncementPriority.high,
        interruptible: true,
      ),
    );
  }

  /// The component works again. Announces only if it had been unavailable.
  void recovered(FailureComponent component) {
    if (!_unavailable.remove(component)) return;

    _emit();
    _announce(
      Announcement(
        key: 'recovered:${component.name}',
        text: recoveredText[component]!,
        interruptible: true,
      ),
    );
  }

  void dispose() => _changes.close();

  void _emit() {
    if (!_changes.isClosed) _changes.add(unavailable);
  }

  void _safe(void Function() action) {
    try {
      action();
    } catch (_) {
      // Recording must never break error handling.
    }
  }
}
