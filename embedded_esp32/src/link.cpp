#include "link.h"

#include <WiFi.h>

#include "config.h"

void Link::begin() {
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);  // düşük gecikme; ToF akışı sık
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  lastWifiAttemptMs_ = millis();

  socket_.onEvent([this](WStype_t type, uint8_t* payload, size_t length) {
    onEvent(type, payload, length);
  });
}

void Link::loop() {
  if (WiFi.status() == WL_CONNECTED) {
    const String gateway = WiFi.gatewayIP().toString();

    // Hotspot yeniden kurulursa ağ geçidi değişebilir.
    if (!socketStarted_ || gateway != gateway_) {
      gateway_ = gateway;
      startSocket();
    }

    socket_.loop();
    return;
  }

  if (socketStarted_) stopSocket();

  const uint32_t now = millis();

  if (now - lastWifiAttemptMs_ >= cfg::kWifiRetryMs) {
    lastWifiAttemptMs_ = now;
    Serial.println("[wifi] baglanti yok, yeniden deneniyor");
    WiFi.disconnect();
    WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  }
}

bool Link::sendBinary(uint8_t* data, size_t length) {
  if (!connected_) return false;

  return socket_.sendBIN(data, length);
}

void Link::startSocket() {
  Serial.printf("[ws] baglaniliyor: ws://%s:%u%s\n", gateway_.c_str(),
                cfg::kServerPort, cfg::kServerPath);

  socket_.disconnect();
  socket_.begin(gateway_, cfg::kServerPort, cfg::kServerPath);
  socket_.setReconnectInterval(cfg::kWsReconnectMs);
  socket_.enableHeartbeat(cfg::kWsPingMs, cfg::kWsPongTimeoutMs,
                          cfg::kWsMissedPongs);

  socketStarted_ = true;
}

void Link::stopSocket() {
  socket_.disconnect();
  socketStarted_ = false;
  setConnected(false);
}

void Link::setConnected(bool connected) {
  if (connected_ == connected) return;

  connected_ = connected;

  if (onConnectionChanged) onConnectionChanged(connected);
}

void Link::onEvent(WStype_t type, uint8_t* payload, size_t length) {
  switch (type) {
    case WStype_CONNECTED: {
      Serial.println("[ws] baglandi");

      // `connected_` HELLO'dan önce true olmalı ki sendBinary çalışsın.
      setConnected(true);

      uint8_t hello[48];
      const size_t size =
          proto::encodeHello(hello, sizeof(hello), cfg::kFirmwareVersion);

      if (size > 0) sendBinary(hello, size);
      break;
    }

    case WStype_DISCONNECTED:
      Serial.println("[ws] baglanti koptu");
      setConnected(false);
      break;

    case WStype_BIN:
      handleMessage(payload, length);
      break;

    default:
      break;
  }
}

void Link::handleMessage(const uint8_t* payload, size_t length) {
  proto::Message message;

  if (!proto::decode(payload, length, message)) {
    Serial.printf("[ws] gecersiz mesaj (%u bayt)\n",
                  static_cast<unsigned>(length));
    return;
  }

  switch (message.type) {
    case proto::Incoming::kHaptic:
      if (onHaptic) onHaptic(message.haptic);
      break;

    case proto::Incoming::kCaptureRequest:
      if (onCaptureRequest) {
        onCaptureRequest(static_cast<proto::Resolution>(message.resolution));
      }
      break;

    case proto::Incoming::kFrameDone:
      if (onFrameDone) onFrameDone(message.frameSequence);
      break;
  }
}
