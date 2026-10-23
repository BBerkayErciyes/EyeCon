import 'dart:async';

import '../../domain/ports/signal_source_port.dart';
import 'device_link.dart';

/// Gerçek ESP32: telefon WebSocket sunucusunu açar, gözlük istemci olarak bağlanır.
class DeviceSignalSource implements SignalSourcePort {
  final DeviceLink _link;

  final Completer<void> _never = Completer<void>();

  DeviceSignalSource(this._link);

  @override
  Future<void> get finished => _never.future;

  @override
  String get label => 'Gözlük (WebSocket)';

  @override
  Future<void> start() => _link.start();

  /// Sunucu açık kalır (gözlük yeniden bağlanabilir); kapatma provider ömrüne
  /// bağlıdır, çünkü `DeviceLink` kapatıldıktan sonra yeniden başlatılamaz.
  @override
  Future<void> stop() async {}
}
