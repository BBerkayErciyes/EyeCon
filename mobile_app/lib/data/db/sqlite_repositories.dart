import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/entities/model_profile.dart';
import '../../domain/entities/operating_mode.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/repositories.dart';
import '../../domain/localization/app_language.dart';

String _encode(Map<String, Object?> payload) => jsonEncode(payload);

Map<String, Object?> _decode(Object? raw) {
  if (raw is! String || raw.isEmpty) return const {};

  final decoded = jsonDecode(raw);

  return decoded is Map ? decoded.cast<String, Object?>() : const {};
}

T _byName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final value in values) {
    if (value.name == name) return value;
  }

  return fallback;
}

class SqliteSettingsRepository implements SettingsRepository {
  final Database _db;
  final DateTime Function() _clock;

  SqliteSettingsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  @override
  Future<UserSettings> load() async {
    final rows = await _db.query('UserSettings', where: 'id = 1');

    if (rows.isEmpty) return const UserSettings();

    final row = rows.single;
    final verified = row['emergency_verified_at'] as int?;
    final modeIndex = row['last_user_mode'] as int;

    return UserSettings(
      language: AppLanguage.parse(row['language'] as String?),
      ttsRate: (row['tts_rate'] as num).toDouble(),
      ttsVolume: (row['tts_volume'] as num).toDouble(),
      hapticIntensity: row['haptic_intensity'] as int,
      lastUserMode: modeIndex >= 0 && modeIndex < OperatingMode.values.length
          ? OperatingMode.values[modeIndex]
          : null,
      emergencyName: row['emergency_name'] as String,
      emergencyNumber: row['emergency_number'] as String,
      emergencyVerifiedAt: verified == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(verified),
      modelProfile: ModelProfile.parse(row['model_profile'] as String?),
      modelProfileAuto: (row['model_profile_auto'] as int? ?? 1) != 0,
      capturePreset: CapturePreset.parse(row['capture_preset'] as String?),
      modelVariant: row['model_variant'] as String?,
      onboardingDone: (row['onboarding_done'] as int? ?? 0) != 0,
      developerMode: (row['developer_mode'] as int? ?? 0) != 0,
      framePreviewEnabled: (row['frame_preview'] as int? ?? 1) != 0,
      productLookupEnabled: (row['product_lookup'] as int? ?? 0) != 0,
      allergenProfile: [
        for (final t in ((row['allergen_profile'] as String?) ?? '').split(','))
          if (t.isNotEmpty) t,
      ],
      appearance: AppAppearance.parse(row['appearance'] as String?),
      speechEnabled: (row['speech_enabled'] as int? ?? 1) != 0,
      vibrationEnabled: (row['vibration_enabled'] as int? ?? 1) != 0,
      ttsVoice: row['tts_voice'] as String?,
    );
  }

  @override
  Future<void> save(UserSettings settings) {
    return _db.insert('UserSettings', {
      'id': 1,
      'language': settings.language.tag,
      'tts_rate': settings.ttsRate,
      'tts_volume': settings.ttsVolume,
      'haptic_intensity': settings.hapticIntensity,
      // -1 = never picked (the column is NOT NULL).
      'last_user_mode': settings.lastUserMode?.index ?? -1,
      'emergency_name': settings.emergencyName,
      'emergency_number': settings.emergencyNumber,
      'emergency_verified_at':
          settings.emergencyVerifiedAt?.millisecondsSinceEpoch,
      'model_profile': settings.modelProfile.id,
      'model_profile_auto': settings.modelProfileAuto ? 1 : 0,
      'capture_preset': settings.capturePreset.name,
      'model_variant': settings.modelVariant,
      'onboarding_done': settings.onboardingDone ? 1 : 0,
      'developer_mode': settings.developerMode ? 1 : 0,
      'frame_preview': settings.framePreviewEnabled ? 1 : 0,
      'product_lookup': settings.productLookupEnabled ? 1 : 0,
      'allergen_profile': settings.allergenProfile.join(','),
      'appearance': settings.appearance.name,
      'speech_enabled': settings.speechEnabled ? 1 : 0,
      'vibration_enabled': settings.vibrationEnabled ? 1 : 0,
      'tts_voice': settings.ttsVoice,
      'updated_at': _clock().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

class SqliteEventLogRepository implements EventLogRepository {
  final Database _db;

  SqliteEventLogRepository(this._db);

  @override
  Future<int> add(EventLogEntry entry) {
    return _db.insert('EventLog', {
      'ts': entry.at.millisecondsSinceEpoch,
      'type': entry.type.name,
      'severity': entry.severity.name,
      'payload': _encode(entry.payload),
    });
  }

  @override
  Future<List<EventLogEntry>> recent({int limit = 50, EventType? type}) async {
    final rows = await _db.query(
      'EventLog',
      where: type == null ? null : 'type = ?',
      whereArgs: type == null ? null : [type.name],
      orderBy: 'ts DESC, id DESC',
      limit: limit,
    );

    return [
      for (final row in rows)
        EventLogEntry(
          id: row['id'] as int,
          at: DateTime.fromMillisecondsSinceEpoch(row['ts'] as int),
          type: _byName(EventType.values, row['type'], EventType.error),
          severity: _byName(
            EventSeverity.values,
            row['severity'],
            EventSeverity.info,
          ),
          payload: _decode(row['payload']),
        ),
    ];
  }

  @override
  Future<void> prune({required DateTime before, int maxRows = 5000}) async {
    await _db.delete(
      'EventLog',
      where: 'ts < ?',
      whereArgs: [before.millisecondsSinceEpoch],
    );
    await _db.rawDelete(
      'DELETE FROM EventLog WHERE id NOT IN '
      '(SELECT id FROM EventLog ORDER BY ts DESC, id DESC LIMIT ?)',
      [maxRows],
    );
  }
}

class SqliteRecognitionRepository implements RecognitionRepository {
  final Database _db;

  SqliteRecognitionRepository(this._db);

  @override
  Future<int> add(RecognitionRecord record) {
    return _db.insert('RecognitionResult', {
      'ts': record.at.millisecondsSinceEpoch,
      'kind': record.kind.name,
      'trigger': record.trigger.name,
      'mode': record.mode?.index,
      'summary': record.summary,
      'payload': _encode(record.payload),
      'confidence': record.confidence,
      'tof_left_mm': record.tofLeftMm,
      'tof_right_mm': record.tofRightMm,
      'latency_ms': record.latencyMs,
    });
  }

  @override
  Future<List<RecognitionRecord>> recent({int limit = 50}) async {
    final rows = await _db.query(
      'RecognitionResult',
      orderBy: 'ts DESC, id DESC',
      limit: limit,
    );

    return [
      for (final row in rows)
        RecognitionRecord(
          id: row['id'] as int,
          at: DateTime.fromMillisecondsSinceEpoch(row['ts'] as int),
          kind: _byName(
            RecognitionKind.values,
            row['kind'],
            RecognitionKind.object,
          ),
          trigger: _byName(
            RecognitionTrigger.values,
            row['trigger'],
            RecognitionTrigger.ui,
          ),
          mode: switch (row['mode']) {
            final int i when i >= 0 && i < OperatingMode.values.length =>
              OperatingMode.values[i],
            _ => null,
          },
          summary: row['summary'] as String,
          payload: _decode(row['payload']),
          confidence: (row['confidence'] as num?)?.toDouble(),
          tofLeftMm: row['tof_left_mm'] as int?,
          tofRightMm: row['tof_right_mm'] as int?,
          latencyMs: row['latency_ms'] as int?,
        ),
    ];
  }
}
