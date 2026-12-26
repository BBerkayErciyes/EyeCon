import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/search_providers.dart';
import '../../app/providers/speech_providers.dart';
import '../../domain/entities/announcement.dart';
import '../../domain/entities/search_target.dart';
import '../../domain/localization/app_language.dart';

/// "Eşya bul" modunu açar/kapatır ve değişikliği sesli bildirir. Seçili hedef
/// `searchTargetProvider`'da tutulur; engel yönlendirmesini `ObstacleReporter` yapar.
class SearchModeController {
  final Ref _ref;

  SearchModeController(this._ref);

  SearchTarget? get current => _ref.read(searchTargetProvider);

  /// `null` arama modunu kapatır.
  void select(SearchTarget? target) {
    if (identical(target, current)) return;

    _ref.read(searchTargetProvider.notifier).state = target;

    // In Home the glasses give no obstacle warning: do not say it is on again.
    final warningOff = glassesWarningOff(
      _ref.read(appEnvironmentProvider),
      _ref.read(modePortProvider).state,
    );
    final text = target == null
        ? warningOff
              ? tr(
                  'Arama modu kapatıldı. Ev modunda engel uyarısı kapalı.',
                  'Search mode off. In Home mode the obstacle warning is off.',
                )
              : tr(
                  'Arama modu kapatıldı. Engel uyarıları açık.',
                  'Search mode off. Obstacle warnings are on.',
                )
        : tr(
            'Arama modu: ${target.label} aranıyor. Diğer engel uyarıları kapalı.',
            'Search mode: looking for ${target.label}. Other obstacle warnings are off.',
          );

    _ref
        .read(announcementQueueProvider)
        .enqueue(
          Announcement(
            key: 'search:mode:${target?.className}',
            text: text,
            priority: AnnouncementPriority.high,
          ),
        );
  }
}

final searchModeControllerProvider = Provider<SearchModeController>(
  (ref) => SearchModeController(ref),
);
