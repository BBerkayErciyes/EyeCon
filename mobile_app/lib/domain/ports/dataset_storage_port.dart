import 'dart:typed_data';

/// Where the developer dataset recorder puts its images. Local storage only: nothing behind
/// this port sends anything anywhere.
abstract class DatasetStoragePort {
  /// Creates a new, empty folder for one recording session. Throws when there is no storage
  /// the user can reach over USB.
  Future<DatasetSession> createSession(DateTime startedAt);
}

abstract class DatasetSession {
  /// Full path, shown to the developer.
  String get path;

  /// Free bytes where the session lives; `null` = could not be read.
  Future<int?> freeBytes();

  /// Writes [bytes] unchanged. A failed write leaves no half image behind.
  Future<void> writeFrame(String fileName, Uint8List bytes);
}
