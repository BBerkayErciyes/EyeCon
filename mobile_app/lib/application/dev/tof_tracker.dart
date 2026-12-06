import '../../domain/entities/distance_reading.dart';

/// No message for this long marks a ToF side "stale" (the firmware sends ~16 per second).
const Duration kTofStale = Duration(milliseconds: 500);

// Firmware distance-to-duty formula (embedded_esp32/hw_bench/tof_motor_simple). The phone only
// COMPUTES the expected value; it never measures what the motor really gets.
const double kDutyFarM = 2.0; // duty = kDutyMinPercent from here inwards
const double kDutyNearM = 0.2; // duty = kDutyMaxPercent at or below this
const double kDutyOffM = 2.5; // motor off above this
const int kDutyMinPercent = 40;
const int kDutyMaxPercent = 100;

enum DutyZone {
  /// Above [kDutyOffM], or an invalid reading: motor off.
  off,

  /// From [kDutyFarM] to [kDutyOffM]: the firmware keeps its current state (on stays at the
  /// minimum duty, off stays off). Depends on history, so there is no single number.
  hold,

  /// [kDutyNearM] to [kDutyFarM]: linear ramp.
  ramp,

  /// At or below [kDutyNearM].
  max,
}

class ExpectedDuty {
  final DutyZone zone;

  /// `null` only in [DutyZone.hold].
  final int? percent;

  const ExpectedDuty(this.zone, this.percent);
}

/// duty = 40 + 60 * (2.0 - d) / 1.8 percent for 0.2 m <= d < 2.0 m; 100 below 0.2 m; hold
/// from 2.0 to 2.5 m; 0 above 2.5 m. Computed, not measured.
ExpectedDuty expectedDuty(double meters) {
  if (meters > kDutyOffM) return const ExpectedDuty(DutyZone.off, 0);
  if (meters >= kDutyFarM) return const ExpectedDuty(DutyZone.hold, null);
  if (meters <= kDutyNearM) {
    return const ExpectedDuty(DutyZone.max, kDutyMaxPercent);
  }

  final percent =
      kDutyMinPercent +
      (kDutyMaxPercent - kDutyMinPercent) *
          (kDutyFarM - meters) /
          (kDutyFarM - kDutyNearM);

  return ExpectedDuty(DutyZone.ramp, percent.round());
}

/// What the screen shows for one ToF side.
class ToFView {
  final TofSide side;

  /// `null` until the first message.
  final RangeStatus? status;
  final int? distanceMm;

  /// Time since the last message, `null` = none yet.
  final Duration? age;

  bool get hasData => age != null;
  bool get stale => age == null || age! > kTofStale;
  bool get valid => !stale && status == RangeStatus.valid && distanceMm != null;
  double? get meters => distanceMm == null ? null : distanceMm! / 1000.0;

  /// `null` while there is no usable reading (no data, stale or invalid).
  ExpectedDuty? get expected {
    final m = meters;

    return valid && m != null ? expectedDuty(m) : null;
  }

  const ToFView({
    required this.side,
    required this.status,
    required this.distanceMm,
    required this.age,
  });
}

class ToFTracker {
  final TofSide side;
  DistanceReading? _last;
  int _count = 0;

  ToFTracker(this.side);

  /// Messages received since creation or the last [reset].
  int get count => _count;

  void update(DistanceReading reading) {
    if (reading.side != side) return;

    _last = reading;
    _count++;
  }

  ToFView view(DateTime now) {
    final last = _last;

    if (last == null) {
      return ToFView(side: side, status: null, distanceMm: null, age: null);
    }

    final age = now.difference(last.timestamp);

    return ToFView(
      side: side,
      status: last.status,
      distanceMm: last.distanceMm,
      age: age.isNegative ? Duration.zero : age,
    );
  }

  void reset() {
    _last = null;
    _count = 0;
  }
}
