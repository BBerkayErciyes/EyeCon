import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/ports/dev_export_port.dart';

/// App-specific storage (visible over USB and in the file manager under the app's own folder;
/// needs no storage permission). Falls back to the app documents folder.
class DevFileExport implements DevExportPort {
  final DateTime Function() _clock;

  DevFileExport({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  @override
  Future<String> save({required String kind, required String content}) async {
    Directory? base;

    try {
      base = await getExternalStorageDirectory();
    } on Object {
      base = null;
    }

    base ??= await getApplicationDocumentsDirectory();

    final dir = Directory(p.join(base.path, 'eyecon_dev'));

    await dir.create(recursive: true);

    final now = _clock();

    String two(int v) => v.toString().padLeft(2, '0');

    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final file = File(p.join(dir.path, 'eyecon_${kind}_$stamp.csv'));

    await file.writeAsString(content, flush: true);

    return file.path;
  }
}
