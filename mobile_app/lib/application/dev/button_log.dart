import '../../domain/entities/device_events.dart';

/// BUTTON_EVENT gestures plus the separate SOS_EVENT (3 s hold). The protocol carries NO hold
/// time: [ButtonLogEntry.holdSeconds] is always `null` ("no data").
enum ButtonKind { single, double, triple, sosHold }

class ButtonLogEntry {
  final DateTime at;

  /// `null` for SOS_EVENT (the message has no side).
  final ButtonSide? side;
  final ButtonKind kind;

  /// Not in the protocol; kept so the screen can say "no data" honestly.
  final double? holdSeconds;

  /// The action the app's code maps this gesture to (EXPECTED, from `ButtonActionController` and
  /// `SosController`; not observed from the glasses).
  final String expectedAction;

  const ButtonLogEntry({
    required this.at,
    required this.side,
    required this.kind,
    required this.expectedAction,
    this.holdSeconds,
  });
}

String expectedActionFor(ButtonKind kind) {
  switch (kind) {
    case ButtonKind.single:
      return 'nesne tanıma';
    case ButtonKind.double:
      return 'metin okuma';
    case ButtonKind.triple:
      return 'mod döngüsü';
    case ButtonKind.sosHold:
      return 'SOS (kuru çalıştırma)';
  }
}

/// Last [capacity] button events, newest first, with per-button and per-gesture counters.
class ButtonLog {
  static const int capacity = 30;

  final List<ButtonLogEntry> _entries = [];
  final Map<ButtonSide, int> _perSide = {
    for (final side in ButtonSide.values) side: 0,
  };
  final Map<ButtonKind, int> _perKind = {
    for (final kind in ButtonKind.values) kind: 0,
  };

  List<ButtonLogEntry> get entries => List.unmodifiable(_entries);
  int countOfSide(ButtonSide side) => _perSide[side] ?? 0;
  int countOfKind(ButtonKind kind) => _perKind[kind] ?? 0;
  int get total => _perKind.values.fold(0, (a, b) => a + b);

  void addButton(ButtonEvent event) {
    final kind = switch (event.gesture) {
      ButtonGesture.single => ButtonKind.single,
      ButtonGesture.double => ButtonKind.double,
      ButtonGesture.triple => ButtonKind.triple,
    };

    _perSide[event.side] = (_perSide[event.side] ?? 0) + 1;
    _add(
      ButtonLogEntry(
        at: event.at,
        side: event.side,
        kind: kind,
        expectedAction: expectedActionFor(kind),
      ),
    );
  }

  void addSos(SosEvent event) {
    _add(
      ButtonLogEntry(
        at: event.at,
        side: null,
        kind: ButtonKind.sosHold,
        expectedAction: expectedActionFor(ButtonKind.sosHold),
      ),
    );
  }

  void _add(ButtonLogEntry entry) {
    _perKind[entry.kind] = (_perKind[entry.kind] ?? 0) + 1;
    _entries.insert(0, entry);

    if (_entries.length > capacity) _entries.removeLast();
  }

  void reset() {
    _entries.clear();
    for (final side in ButtonSide.values) {
      _perSide[side] = 0;
    }
    for (final kind in ButtonKind.values) {
      _perKind[kind] = 0;
    }
  }
}
