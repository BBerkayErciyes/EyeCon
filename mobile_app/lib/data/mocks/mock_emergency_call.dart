import '../../domain/entities/device_events.dart';
import '../../domain/ports/emergency_call_port.dart';

/// Mock ortamı: gerçek arama yapmaz, istenen sonucu döner ve numaraları kaydeder.
class MockEmergencyCall implements EmergencyCallPort {
  final List<String> calls = [];

  SosOutcome result;

  MockEmergencyCall({this.result = SosOutcome.callPlaced});

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<SosOutcome> call(String number) async {
    calls.add(number);

    return result;
  }
}
