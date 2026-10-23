import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/pipeline/latest_frame_slot.dart';

import '../fakes/fakes.dart';

void main() {
  var now = DateTime(2026, 1, 1, 12);
  late List<(int, FrameDropReason)> dropped;
  late LatestFrameSlot slot;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    dropped = [];
    slot = LatestFrameSlot(
      maxAge: const Duration(milliseconds: 500),
      clock: () => now,
      onDrop: (frame, reason) => dropped.add((frame.sequence, reason)),
    );
  });

  test('boş kutu null döner', () {
    expect(slot.take(), isNull);
  });

  test('yeni kare bekleyen eskisinin üzerine yazar ve eskisi bildirilir', () {
    slot
      ..offer(frameAt(1, now))
      ..offer(frameAt(2, now))
      ..offer(frameAt(3, now));

    expect(slot.take()?.sequence, 3);
    expect(slot.take(), isNull);
    expect(dropped, [
      (1, FrameDropReason.overwritten),
      (2, FrameDropReason.overwritten),
    ]);
    expect(slot.offered, 3);
    expect(slot.overwritten, 2);
    expect(slot.taken, 1);
  });

  test('bayat kare verilmez, atıldığı bildirilir', () {
    slot.offer(frameAt(1, now));
    now = now.add(const Duration(milliseconds: 501));

    expect(slot.take(), isNull);
    expect(dropped, [(1, FrameDropReason.stale)]);
    expect(slot.stale, 1);
    expect(slot.hasPending, isFalse);
  });

  test('tam sınırdaki kare hâlâ taze sayılır', () {
    slot.offer(frameAt(1, now));
    now = now.add(const Duration(milliseconds: 500));

    expect(slot.take()?.sequence, 1);
  });
}
