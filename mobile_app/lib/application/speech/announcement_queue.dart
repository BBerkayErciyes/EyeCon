import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/entities/announcement.dart';
import '../../domain/ports/tts_port.dart';

class _Pending {
  final Announcement announcement;
  final DateTime createdAt;
  final int order;

  const _Pending(this.announcement, this.createdAt, this.order);
}

/// Sesli bildirim kuyruğu: öncelik sırası, kritik mesajla kesme, anahtar başına
/// cooldown (artan öncelik cooldown'u aşar) ve bayatlayan mesajı atma.
class AnnouncementQueue {
  final TtsPort _tts;
  final DateTime Function() _clock;
  final void Function(String line) _log;

  /// False while the user has turned the announcements off.
  final bool Function() _speechEnabled;

  /// Aynı anahtarlı mesajın tekrar kabul edilmesi için gereken süre.
  final Duration cooldown;

  /// Kuyrukta bu kadar bekleyen mesaj artık geçersizdir.
  final Duration maxAge;

  final List<_Pending> _pending = [];
  final Map<String, ({DateTime at, AnnouncementPriority priority})> _accepted =
      {};

  final StreamController<({Announcement announcement, DateTime at})> _started =
      StreamController<({Announcement announcement, DateTime at})>.broadcast();

  final StreamController<Announcement> _interrupted =
      StreamController<Announcement>.broadcast();

  final StreamController<Announcement> _dropped =
      StreamController<Announcement>.broadcast();

  Completer<void>? _idle;
  AnnouncementPriority? _speakingPriority;
  Announcement? _speaking;
  bool _speakingInterruptible = false;
  bool _speakingExclusive = false;
  bool _draining = false;
  bool _disposed = false;
  int _order = 0;

  int droppedStale = 0;
  int suppressedByCooldown = 0;

  AnnouncementQueue({
    required TtsPort tts,
    this.cooldown = const Duration(seconds: 4),
    this.maxAge = const Duration(seconds: 3),
    DateTime Function()? clock,
    void Function(String line)? log,
    bool Function()? speechEnabled,
  }) : _tts = tts,
       _log = log ?? _debugLog,
       _speechEnabled = speechEnabled ?? _always,
       _clock = clock ?? DateTime.now;

  static bool _always() => true;

  static void _debugLog(String line) {
    if (kDebugMode) debugPrint(line);
  }

  /// `[TTS]` developer line. User-captured content (barcode, OCR text, product
  /// name) is never written: only its kind and length.
  void _logSpoken(Announcement a) => _log(
    a.source == null
        ? '[TTS] ${a.text}'
        : '[TTS] kaynak=${a.source} uzunluk=${a.text.length}',
  );

  int get pendingCount => _pending.length;

  /// TTS'e `speak` komutu verildiği her an yayınlanır (gecikme ölçümü için).
  Stream<({Announcement announcement, DateTime at})> get started =>
      _started.stream;

  /// Konuşma ve bekleyen mesaj kalmayınca tamamlanır.
  Future<void> get whenIdle {
    if (!_draining && _pending.isEmpty) return Future<void>.value();

    return (_idle ??= Completer<void>()).future;
  }

  /// Konuşurken başka bir mesaj tarafından kesilen mesajlar (günlük/teşhis için).
  Stream<Announcement> get interrupted => _interrupted.stream;

  /// Announcements that were accepted by [enqueue]'s caller but will never be
  /// spoken: suppressed by the [cooldown], dropped as stale (waited longer than
  /// [maxAge]) or removed by [dropPending]. Lets a producer that tracks
  /// "already announced" (the obstacle policy) forget them.
  Stream<Announcement> get dropped => _dropped.stream;

  /// Bekleyenlerden [test]'i sağlamayanları siler (konuşan mesaja dokunmaz).
  /// Okuma başlarken eski engel mesajlarının okumadan sonra bayat konuşulmasını önler.
  int dropPending(bool Function(Announcement announcement) keep) {
    final removed = [
      for (final p in _pending)
        if (!keep(p.announcement)) p.announcement,
    ];

    _pending.removeWhere((p) => !keep(p.announcement));

    for (final announcement in removed) {
      _discard(announcement);
    }

    return removed.length;
  }

  /// Silences what [test] matches: waiting items are dropped and, if the one
  /// being spoken matches, it is cut. Everything else goes on.
  void stopWhere(bool Function(Announcement announcement) test) {
    dropPending((a) => !test(a));

    final speaking = _speaking;

    if (speaking != null && test(speaking)) unawaited(_tts.stop());
  }

  void resetCounters() {
    droppedStale = 0;
    suppressedByCooldown = 0;
  }

  bool get isSpeaking => _speakingPriority != null;

  void enqueue(Announcement announcement) {
    if (_disposed) return;

    final now = _clock();
    final last = _accepted[announcement.key];

    if (last != null &&
        now.difference(last.at) < cooldown &&
        announcement.priority.index <= last.priority.index) {
      suppressedByCooldown++;

      // The cooldown record belongs to the earlier, spoken item and stays.
      if (!_dropped.isClosed) _dropped.add(announcement);
      return;
    }

    _accepted[announcement.key] = (at: now, priority: announcement.priority);

    // Aynı anahtarlı bekleyen eski mesajın yerine yenisi geçer.
    _pending.removeWhere((p) => p.announcement.key == announcement.key);
    _pending.add(_Pending(announcement, now, _order++));

    final speaking = _speakingPriority;

    if (speaking != null) {
      final criticalOverNormal =
          announcement.priority == AnnouncementPriority.critical &&
          speaking != AnnouncementPriority.critical;
      final overInterruptible =
          _speakingInterruptible && !announcement.interruptible;
      final urgentOverExclusive = _speakingExclusive && announcement.urgent;

      if (criticalOverNormal || overInterruptible || urgentOverExclusive) {
        final cut = _speaking;

        if (cut != null && !_interrupted.isClosed) _interrupted.add(cut);

        unawaited(_tts.stop());
      }
    }

    if (!_draining) unawaited(_drain());
  }

  Future<void> _drain() async {
    _draining = true;

    try {
      while (!_disposed) {
        final next = _takeNext();

        if (next == null) break;

        _speakingPriority = next.announcement.priority;
        _speakingInterruptible = next.announcement.interruptible;
        _speakingExclusive = next.announcement.exclusive;
        _speaking = next.announcement;
        _started.add((announcement: next.announcement, at: _clock()));

        try {
          // Muted items pass through like an instantly finished sentence, so
          // everything that waits for the queue goes on.
          if (next.announcement.always ||
              next.announcement.urgent ||
              _speechEnabled()) {
            _logSpoken(next.announcement);
            await _tts.speak(next.announcement.text);
          }
        } catch (_) {
          // Başarısız konuşma kuyruğu durdurmamalı.
        } finally {
          _speakingPriority = null;
          _speaking = null;
          _speakingExclusive = false;
        }
      }
    } finally {
      _draining = false;

      final idle = _idle;
      _idle = null;
      idle?.complete();
    }
  }

  /// En yüksek öncelikli, bayatlamamış mesajı verir (eşitlikte en eskisi).
  _Pending? _takeNext() {
    final now = _clock();

    while (_pending.isNotEmpty) {
      _pending.sort((a, b) {
        final byPriority = b.announcement.priority.index.compareTo(
          a.announcement.priority.index,
        );

        return byPriority != 0 ? byPriority : a.order.compareTo(b.order);
      });

      final candidate = _pending.removeAt(0);

      if (!candidate.announcement.exclusive &&
          now.difference(candidate.createdAt) > maxAge) {
        droppedStale++;
        _discard(candidate.announcement);
        continue;
      }

      return candidate;
    }

    return null;
  }

  /// Bekleyenleri siler ve konuşmayı keser; kuyruk sonra yeniden kullanılabilir.
  /// Never spoken: no cooldown record may mute its retry, and listeners are told.
  void _discard(Announcement announcement) {
    _accepted.remove(announcement.key);

    if (!_dropped.isClosed) _dropped.add(announcement);
  }

  Future<void> clear() async {
    _pending.clear();
    _accepted.clear();

    await _tts.stop();
  }

  Future<void> dispose() async {
    if (_disposed) return;

    _disposed = true;
    _pending.clear();

    await _tts.stop();
    await _started.close();
    await _interrupted.close();
    await _dropped.close();
  }
}
