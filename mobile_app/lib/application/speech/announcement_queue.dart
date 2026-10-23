import 'dart:async';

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

  /// Aynı anahtarlı mesajın tekrar kabul edilmesi için gereken süre.
  final Duration cooldown;

  /// Kuyrukta bu kadar bekleyen mesaj artık geçersizdir.
  final Duration maxAge;

  final List<_Pending> _pending = [];
  final Map<String, ({DateTime at, AnnouncementPriority priority})> _accepted =
      {};

  final StreamController<({Announcement announcement, DateTime at})> _started =
      StreamController<({Announcement announcement, DateTime at})>.broadcast();

  Completer<void>? _idle;
  AnnouncementPriority? _speakingPriority;
  bool _speakingInterruptible = false;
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
  })  : _tts = tts,
        _clock = clock ?? DateTime.now;

  int get pendingCount => _pending.length;

  /// TTS'e `speak` komutu verildiği her an yayınlanır (gecikme ölçümü için).
  Stream<({Announcement announcement, DateTime at})> get started =>
      _started.stream;

  /// Konuşma ve bekleyen mesaj kalmayınca tamamlanır.
  Future<void> get whenIdle {
    if (!_draining && _pending.isEmpty) return Future<void>.value();

    return (_idle ??= Completer<void>()).future;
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

      if (criticalOverNormal || overInterruptible) unawaited(_tts.stop());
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
        _started.add((announcement: next.announcement, at: _clock()));

        try {
          await _tts.speak(next.announcement.text);
        } catch (_) {
          // Başarısız konuşma kuyruğu durdurmamalı.
        } finally {
          _speakingPriority = null;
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
        final byPriority =
            b.announcement.priority.index.compareTo(a.announcement.priority.index);

        return byPriority != 0 ? byPriority : a.order.compareTo(b.order);
      });

      final candidate = _pending.removeAt(0);

      if (now.difference(candidate.createdAt) > maxAge) {
        droppedStale++;
        continue;
      }

      return candidate;
    }

    return null;
  }

  /// Bekleyenleri siler ve konuşmayı keser; kuyruk sonra yeniden kullanılabilir.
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
  }
}
