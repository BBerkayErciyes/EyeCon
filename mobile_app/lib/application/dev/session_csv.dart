/// Removes anything network-identifying or secret from text that leaves the app (CSV export,
/// event-log export): the paired SSID, IPv4 addresses, host:port pairs and "password: ..."
/// style values. Applied on top of the diagnostics log's own redaction.
class CsvRedactor {
  static final RegExp _ipv4 = RegExp(
    r'\b\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?\b',
  );
  static final RegExp _secretValue = RegExp(
    r'(parola|password|passwd|psk|şifre|sifre)\s*[:=]\s*\S+',
    caseSensitive: false,
  );

  final List<String> _secrets;

  /// [secrets]: exact strings to mask (for example the paired SSID). Empty ones are ignored.
  CsvRedactor({Iterable<String> secrets = const []})
    : _secrets = [
        for (final s in secrets)
          if (s.trim().isNotEmpty) s.trim(),
      ];

  String sanitize(String text) {
    var out = text.replaceAllMapped(
      _secretValue,
      (m) => '${m.group(1)}: [gizli]',
    );

    for (final secret in _secrets) {
      out = out.replaceAll(
        RegExp(RegExp.escape(secret), caseSensitive: false),
        '[ssid]',
      );
    }

    return out.replaceAll(_ipv4, '[adres]');
  }
}

/// One CSV row per sample of a recording session. All values are numbers or enum names; no
/// SSID, password, IP or image ever goes into a row. Bounded: stops growing at [maxRows].
class SessionCsv {
  static const List<String> columns = [
    't_s',
    'tof_a_m',
    'tof_a_status',
    'tof_b_m',
    'tof_b_status',
    'frame_fps',
    'detect_fps',
    'chip_temp_c',
    'thermal_level',
    'button',
  ];

  /// About 70 minutes at four rows per second.
  static const int maxRows = 16000;

  final StringBuffer _buffer = StringBuffer(columns.join(','))..write('\n');
  int _rows = 0;

  int get rows => _rows;
  bool get full => _rows >= maxRows;
  String get text => _buffer.toString();

  /// Empty cell = no data. Returns false once the session is full.
  bool addRow({
    required double elapsedSeconds,
    double? tofAMeters,
    String? tofAStatus,
    double? tofBMeters,
    String? tofBStatus,
    double? frameFps,
    double? detectFps,
    int? chipTempC,
    String? thermalLevel,
    String? button,
  }) {
    if (full) return false;

    String num(double? v, int digits) =>
        v == null ? '' : v.toStringAsFixed(digits);

    _buffer
      ..write(num(elapsedSeconds, 2))
      ..write(',')
      ..write(num(tofAMeters, 3))
      ..write(',')
      ..write(tofAStatus ?? '')
      ..write(',')
      ..write(num(tofBMeters, 3))
      ..write(',')
      ..write(tofBStatus ?? '')
      ..write(',')
      ..write(num(frameFps, 1))
      ..write(',')
      ..write(num(detectFps, 1))
      ..write(',')
      ..write(chipTempC?.toString() ?? '')
      ..write(',')
      ..write(thermalLevel ?? '')
      ..write(',')
      ..write(button ?? '')
      ..write('\n');
    _rows++;

    return true;
  }
}
