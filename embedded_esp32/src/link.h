#pragma once

#include <Arduino.h>
#include <WebSocketsClient.h>

#include <functional>

#include "protocol.h"

/// Telefonun hotspot'una Wi-Fi ile bağlanır ve telefondaki WebSocket
/// sunucusuna istemci olur (adres: hotspot ağ geçidi). Kopmalarda kendiliğinden
/// yeniden bağlanır; bağlanınca önce HELLO gönderir.
class Link {
 public:
  using HapticHandler = std::function<void(const proto::HapticCommand&)>;
  using CaptureHandler = std::function<void(proto::Resolution)>;
  using FrameDoneHandler = std::function<void(uint32_t)>;
  using ConnectionHandler = std::function<void(bool)>;

  HapticHandler onHaptic;
  CaptureHandler onCaptureRequest;
  FrameDoneHandler onFrameDone;
  ConnectionHandler onConnectionChanged;

  void begin();

  /// Her loop turunda çağrılır.
  void loop();

  bool connected() const { return connected_; }

  /// Bağlı değilse false.
  bool sendBinary(uint8_t* data, size_t length);

 private:
  WebSocketsClient socket_;
  bool socketStarted_ = false;
  bool connected_ = false;
  String gateway_;
  uint32_t lastWifiAttemptMs_ = 0;

  void onEvent(WStype_t type, uint8_t* payload, size_t length);
  void handleMessage(const uint8_t* payload, size_t length);
  void setConnected(bool connected);
  void startSocket();
  void stopSocket();
};
