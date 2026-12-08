import '../../domain/entities/device_events.dart';
import '../../domain/ports/emergency_call_port.dart';

/// `--dart-define=EYECON_SOS_DRY_RUN=true`: SOS without a real call, for hardware
/// tests. Ignored in release builds, like the other development overrides.
bool sosDryRunEnabled({required bool define, required bool isRelease}) =>
    define && !isRelease;

/// Log form of a phone number: at most the last 2 digits, never the full number
/// (`+905551112233` -> `***33`). Numbers with 4 digits or fewer are fully masked,
/// since their last 2 digits would give away too much. Empty -> `none`.
String maskPhoneNumber(String number) {
  final digits = number.replaceAll(RegExp(r'\D'), '');

  if (digits.isEmpty) return 'none';
  if (digits.length <= 4) return '***';

  return '***${digits.substring(digits.length - 2)}';
}

/// Emergency-call port that never calls anybody. It logs the masked number it
/// would have dialled ([maskPhoneNumber]) and reports success, so the glasses get
/// `SOS_ACK(callPlaced)`.
class DryRunEmergencyCall implements EmergencyCallPort {
  final void Function(String message) _log;

  /// Numbers that would have been called (for tests).
  final List<String> requested = [];

  DryRunEmergencyCall({required void Function(String message) log})
    : _log = log;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<SosOutcome> call(String number) async {
    requested.add(number);
    _log(
      '[SOS] DRY RUN: no call placed (number=${maskPhoneNumber(number)}), '
      'ACK callPlaced',
    );

    return SosOutcome.callPlaced;
  }
}
