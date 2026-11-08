import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/persistence_providers.dart';
import '../../domain/entities/persistence.dart';

class ActivityState {
  /// En yeni önce (en çok [RecentActivityController.maxEvents]).
  final List<EventLogEntry> events;

  /// Son tanıma sonucu (nesne / metin / barkod); yoksa null.
  final RecognitionRecord? lastResult;

  const ActivityState({this.events = const [], this.lastResult});
}

/// Ana ekran için "Son etkinlikler" ve "Son sonuç": açılışta depodan okur,
/// sonra yeni günlük satırlarını ve tanıma kayıtlarını canlı izler.
class RecentActivityController extends Notifier<ActivityState> {
  static const int maxEvents = 5;

  StreamSubscription<EventLogEntry>? _events;
  StreamSubscription<RecognitionRecord>? _results;

  @override
  ActivityState build() {
    ref.onDispose(() {
      unawaited(_events?.cancel());
      unawaited(_results?.cancel());
    });

    _events = ref.read(eventLoggerProvider).logged.listen(_onEvent);
    _results = ref.read(recognitionFeedProvider).added.listen(_onResult);
    unawaited(_load());

    return const ActivityState();
  }

  Future<void> _load() async {
    try {
      final events = await ref
          .read(eventLogRepositoryProvider)
          .recent(limit: maxEvents);
      final results = await ref
          .read(recognitionRepositoryProvider)
          .recent(limit: 1);

      // Yükleme sürerken gelen canlı kayıtlar ezilmesin.
      final live = state;

      state = ActivityState(
        events: live.events.isNotEmpty ? live.events : events,
        lastResult: live.lastResult ?? (results.isEmpty ? null : results.first),
      );
    } catch (_) {
      // Okunamazsa liste boş kalır.
    }
  }

  void _onEvent(EventLogEntry entry) {
    state = ActivityState(
      events: [entry, ...state.events].take(maxEvents).toList(),
      lastResult: state.lastResult,
    );
  }

  void _onResult(RecognitionRecord record) {
    state = ActivityState(events: state.events, lastResult: record);
  }
}

final recentActivityControllerProvider =
    NotifierProvider<RecentActivityController, ActivityState>(
      RecentActivityController.new,
    );
