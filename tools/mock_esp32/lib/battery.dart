/// LiPo discharge table decided for protocol v2 (open question #7): (millivolts, percent),
/// highest first. Values between two points are interpolated linearly.
const List<(int mv, int pct)> lipoTable = [
  (4200, 100),
  (4110, 90),
  (4020, 80),
  (3950, 70),
  (3870, 60),
  (3840, 50),
  (3800, 40),
  (3770, 30),
  (3730, 20),
  (3710, 15),
  (3690, 10),
  (3610, 5),
  (3270, 0),
];

/// Cell voltage in mV for a battery percentage (0..100), from [lipoTable].
/// The firmware goes the other way (measured mV -> %); the mock only knows the % it was given.
int batteryMvForPct(int pct) {
  if (pct >= 100) return lipoTable.first.$1;
  if (pct <= 0) return lipoTable.last.$1;
  for (var i = 0; i < lipoTable.length - 1; i++) {
    final (hiMv, hiPct) = lipoTable[i];
    final (loMv, loPct) = lipoTable[i + 1];
    if (pct <= hiPct && pct >= loPct) {
      return loMv + ((hiMv - loMv) * (pct - loPct) / (hiPct - loPct)).round();
    }
  }
  return lipoTable.last.$1; // unreachable: the table covers 0..100
}
