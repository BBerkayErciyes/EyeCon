#pragma once

#include <Arduino.h>
#include <esp_camera.h>

#include "protocol.h"

namespace cam {

/// OV2640'ı VGA JPEG için başlatır (kareler PSRAM'de).
bool begin();

/// Son istenen çözünürlükte güncel kareyi döner; boyutu tutmayan bayat
/// kareleri atar. Çağıran `esp_camera_fb_return` ile geri vermelidir.
camera_fb_t* grab();

/// Çözünürlüğü değiştirir (beklemez; bayat kareleri `grab()` atar).
bool setResolution(proto::Resolution resolution);

/// Varsayılan VGA'ya döner (beklemez).
void restoreDefault();

}  // namespace cam
