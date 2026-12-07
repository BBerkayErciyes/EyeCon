import '../../domain/entities/haptic_command.dart';
import '../../domain/ports/device_ports.dart';
import '../../domain/services/haptic_strength.dart';

/// Kullanıcının titreşim şiddeti ayarını (yüzde) komutlara uygular.
///
/// The user's level alone decides the intensity (see [hapticIntensityForLevel]):
/// warning and danger commands are told apart by pattern and duration, because a
/// weaker intensity would fall below what the motors can be felt at.
class ScaledHapticPort implements HapticPort {
  final HapticPort _inner;
  final int Function() _percent;

  ScaledHapticPort(this._inner, this._percent);

  @override
  Future<void> send(HapticCommand command) {
    return _inner.send(
      HapticCommand(
        side: command.side,
        pattern: command.pattern,
        intensity: hapticIntensityForLevel(_percent()),
        duration: command.duration,
      ),
    );
  }
}
