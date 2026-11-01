import 'device_protocol_v2.dart';

/// HELLO sürüm denetimi (docs/device_protocol_v2.md §3).
///
/// Uyumlu <=> `eş.protocolVersion >= kendi.minCompatible` VE
/// `kendi.protocolVersion >= eş.minCompatible`. İki taraf bağımsız değerlendirir.
class HandshakePolicy {
  final int version;
  final int minCompatible;

  const HandshakePolicy({
    this.version = protocolV2Version,
    this.minCompatible = protocolV2MinCompatible,
  });

  bool isCompatible({
    required int peerVersion,
    required int peerMinCompatible,
  }) {
    return peerVersion >= minCompatible && version >= peerMinCompatible;
  }
}
