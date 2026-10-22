
import '../models/vision_command.dart';

class VoiceCommandParser {
  static const Map<String, String> _objectAliases = {
    'cup': 'cup',
    'mug': 'cup',
    'bardak': 'cup',
    'fincan': 'cup',
    'bardağımı': 'cup',
    'bardağı': 'cup',
    'bardağım': 'cup',

    'şişemi': 'bottle',
    'şişeyi': 'bottle',

    'sandalyemi': 'chair',
    'sandalyeyi': 'chair',

    'adamı': 'person',
    'insanı': 'person',
    'bottle': 'bottle',
    'water bottle': 'bottle',
    'şişe': 'bottle',
    'su şişesi': 'bottle',

    'chair': 'chair',
    'sandalye': 'chair',

    'person': 'person',
    'insan': 'person',
    'kişi': 'person',

    'book': 'book',
    'kitap': 'book',

    'cell phone': 'cell phone',
    'phone': 'cell phone',
    'telefon': 'cell phone',

    'laptop': 'laptop',
    'bilgisayar': 'laptop',

    'tv': 'tv',
    'television': 'tv',
    'televizyon': 'tv',
  };

  VisionCommand parse(String spokenText) {
    final text = spokenText
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[?.!,;:]'), '');

    if (text.isEmpty) {
      return const VisionCommand(
        action: VisionAction.unknown,
      );
    }

    if (_containsAny(text, [
      'read this',
      'read text',
      'read the text',
      'metni oku',
      'yazıyı oku',
      'bunu oku',
    ])) {
      return const VisionCommand(
        action: VisionAction.readText,
      );
    }

    if (_containsAny(text, [
      'describe the scene',
      'describe surroundings',
      'describe my surroundings',
      'ortamı tarif et',
      'etrafımı anlat',
    ])) {
      return const VisionCommand(
        action: VisionAction.describeScene,
      );
    }

    if (_containsAny(text, [
      'what is in front of me',
      'what can you see',
      'what do you see',
      'önümde ne var',
      'ne görüyorsun',
      'etrafımda ne var',
    ])) {
      return const VisionCommand(
        action: VisionAction.detectObjects,
      );
    }

    final isFindRequest = _containsAny(text, [
      'find',
      'where is',
      'locate',
      'bul',
      'nerede',
      'ara',
    ]);

    if (isFindRequest) {
      // Daha uzun ifadeleri önce kontrol ediyoruz.
      final aliases = _objectAliases.keys.toList()
        ..sort((a, b) => b.length.compareTo(a.length));

      for (final alias in aliases) {
        final pattern = RegExp(
          '(^|\\s)${RegExp.escape(alias)}(\\s|\$)',
        );

        if (pattern.hasMatch(text)) {
          return VisionCommand(
            action: VisionAction.findItem,
            targetClass: _objectAliases[alias],
          );
        }
      }
    }

    return const VisionCommand(
      action: VisionAction.unknown,
    );
  }

  bool _containsAny(String text, List<String> phrases) {
    return phrases.any(text.contains);
  }
}
