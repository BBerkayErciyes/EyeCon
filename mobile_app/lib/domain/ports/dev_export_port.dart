/// Saves developer exports (CSV text) where the user can fetch them. Text only: no image is
/// ever exported.
abstract class DevExportPort {
  /// Writes [content] to a new file named after [kind] and returns where it went.
  Future<String> save({required String kind, required String content});
}
