import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/ports/dataset_storage_port.dart';

/// Android app-specific external storage: `Android/data/<app>/files/eyecon_dataset/<session>`.
/// No permission needed, readable over USB, removed when the app is uninstalled. The folder is
/// excluded from Android backup (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`), so
/// the images never leave the phone by themselves. No fallback to internal storage: images
/// the user cannot fetch are useless.
class DatasetFileStorage implements DatasetStoragePort {
  static const String folderName = 'eyecon_dataset';
  static const MethodChannel defaultChannel = MethodChannel('eyecon/storage');

  final Future<Directory?> Function() _base;
  final MethodChannel _channel;

  DatasetFileStorage({
    Future<Directory?> Function()? base,
    MethodChannel? channel,
  }) : _base = base ?? getExternalStorageDirectory,
       _channel = channel ?? defaultChannel;

  @override
  Future<DatasetSession> createSession(DateTime startedAt) async {
    final base = await _base();

    if (base == null) throw const FileSystemException('no external storage');

    final root = p.join(base.path, folderName);
    final name = sessionFolderName(startedAt);
    var dir = Directory(p.join(root, name));

    // Two sessions within one second must not share a folder.
    for (var n = 2; dir.existsSync(); n++) {
      dir = Directory(p.join(root, '${name}_$n'));
    }

    await dir.create(recursive: true);

    return _FileSession(dir, _channel);
  }
}

/// `20261226_193005`. Pure; tested.
String sessionFolderName(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');

  return '${at.year}${two(at.month)}${two(at.day)}_'
      '${two(at.hour)}${two(at.minute)}${two(at.second)}';
}

class _FileSession implements DatasetSession {
  final Directory _dir;
  final MethodChannel _channel;

  _FileSession(this._dir, this._channel);

  @override
  String get path => _dir.path;

  @override
  Future<int?> freeBytes() async {
    try {
      return await _channel.invokeMethod<int>('freeBytes', {'path': _dir.path});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> writeFrame(String fileName, Uint8List bytes) async {
    final part = File(p.join(_dir.path, '$fileName.part'));

    try {
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(p.join(_dir.path, fileName));
    } catch (_) {
      try {
        await part.delete();
      } catch (_) {
        // Nothing was written.
      }
      rethrow;
    }
  }
}
