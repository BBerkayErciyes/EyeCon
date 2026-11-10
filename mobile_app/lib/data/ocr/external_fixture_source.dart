import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../application/diagnostics/barcode_fixture_runner.dart';

final RegExp _fixtureName = RegExp(r'^[A-Za-z0-9_.-]+$');

/// A fixture name is a plain file stem: letters, digits, `_`, `.`, `-` only.
/// Path separators, `..` and absolute paths (no `/`, `\` or `:`) are rejected,
/// so a manifest entry can never leave the fixture folder.
bool isValidFixtureName(String name) =>
    _fixtureName.hasMatch(name) && !name.contains('..');

/// `<external files dir>/barcode_fixtures/` (pushed with adb; not in the APK).
class ExternalBarcodeFixtureSource implements BarcodeFixtureSource {
  Future<Directory?> _dir() async {
    final base = await getExternalStorageDirectory();

    return base == null
        ? null
        : Directory('${base.path}${Platform.pathSeparator}barcode_fixtures');
  }

  @override
  Future<String?> manifest() async {
    final dir = await _dir();

    if (dir == null) return null;

    final file = File('${dir.path}${Platform.pathSeparator}manifest.json');

    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<Uint8List> image(String name) async {
    if (!isValidFixtureName(name)) {
      throw ArgumentError('Geçersiz ad.');
    }

    final dir = await _dir();

    return File('${dir!.path}${Platform.pathSeparator}$name.png').readAsBytes();
  }
}
