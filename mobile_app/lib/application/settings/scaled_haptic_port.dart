import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';

/// Kullanıcının titreşim şiddeti ayarını (yüzde) komutlara uygular. Çok düşük
/// ayarda bile titreşim tamamen sönmez (en az 1).
class ScaledHapticPort implements HapticPort {
  final HapticPort _inner;
  final int Function() _percent;

  /// The user's vibration switch; off sends nothing.
  final bool Function()? _enabled;

  ScaledHapticPort(this._inner, this._percent, {bool Function()? enabled})
    : _enabled = enabled;

  @override
  Future<void> send(HapticCommand command) async {
    if (_enabled?.call() == false) return;

    final scaled = (command.intensity * _percent() / 100).round().clamp(1, 255);

    return _inner.send(
      HapticCommand(
        side: command.side,
        pattern: command.pattern,
        intensity: scaled,
        duration: command.duration,
      ),
    );
  }
}
