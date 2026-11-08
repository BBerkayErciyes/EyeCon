import '../../domain/entities/device_events.dart';
import '../../domain/ports/emergency_call_port.dart';

/// `--dart-define=EYECON_SOS_DRY_RUN=true`: SOS without a real call, for hardware
/// tests. Ignored in release builds, like the other development overrides.
bool sosDryRunEnabled({required bool define, required bool isRelease}) =>
    define && !isRelease;

/// Emergency-call port that never calls anybody. It logs the number it would
/// have dialled and reports success, so the glasses get `SOS_ACK(callPlaced)`.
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
    _log('[SOS] DRY RUN: no call placed (number="$number"), ACK callPlaced');

    return SosOutcome.callPlaced;
  }
}
