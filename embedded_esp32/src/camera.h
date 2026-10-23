#pragma once

#include <Arduino.h>
#include <esp_camera.h>

#include "protocol.h"

namespace cam {

/// OV2640'ı VGA JPEG için başlatır (kareler PSRAM'de).
bool begin();

/// Güncel kareyi döner (çağıran `esp_camera_fb_return` ile geri vermelidir).
camera_fb_t* grab();

/// Çözünürlüğü geçici değiştirir ve bayat kareyi atar.
bool setResolution(proto::Resolution resolution);

/// Varsayılan VGA'ya döner.
void restoreDefault();

}  // namespace cam
