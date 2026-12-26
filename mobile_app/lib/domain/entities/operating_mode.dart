/// Kullanıcının seçtiği çalışma modu (docs/architecture_plan.md §2).
enum OperatingMode {
  /// Kamera kapalı; yalnızca ToF + refleks (isteğe bağlı çekim hariç).
  home,

  /// ToF yakınlığında kısa kare patlaması.
  saver,

  /// Sürekli akış; telefonda en yeni kare işlenir.
  full,
}

/// Pil ve bağlantıdan doğan otomatik geçersiz kılmalar.
enum ModeOverride {
  none,

  /// Pil <%15: Full, Saver'a düşürülür.
  lowBattery,

  /// Pil <%5: Wi-Fi erişim noktası kapalı, yalnızca engel uyarısı.
  critical,

  /// İstemci olmadan 2 dk: erişim noktası kapalı, hafif uyku, yalnızca refleks.
  offlineReflex,
}

/// Gözlüğün güç/radyo durumu (yalnızca firmware'in bildirdiği ya da yerel
/// simülasyonun yürüttüğü durum; telefon etkin modu kendisi hesaplamaz).
enum PowerState {
  /// Erişim noktası açık, istemci yok (en çok 2 dk).
  grace,

  /// Erişim noktası açık, istemci bağlı.
  active,

  /// Erişim noktası kapalı, hafif uyku; yalnızca refleks.
  offlineReflex,

  /// Pil <%5: erişim noktası kapalı; yalnızca engel uyarısı.
  criticalStandby,

  /// Kritik pilde düğmeyle uyandırıldı: yalnızca SOS trafiği.
  sosWindow,
}

enum ModeCause { boot, phone, button, override, sync }

class ModeState {
  final OperatingMode userMode;
  final ModeOverride overrideKind;
  final PowerState power;
  final OperatingMode effective;
  final ModeCause cause;

  const ModeState({
    this.userMode = OperatingMode.home,
    this.overrideKind = ModeOverride.none,
    this.power = PowerState.grace,
    this.effective = OperatingMode.home,
    this.cause = ModeCause.boot,
  });

  /// Home: the glasses give no obstacle warning. Follows the USER mode, as the firmware
  /// does; a battery override never turns the warning off. False for the placeholder state
  /// before anything was reported (its `home` is not a choice anyone made).
  bool get obstacleWarningOff =>
      userMode == OperatingMode.home &&
      !(power == PowerState.grace && cause == ModeCause.boot);

  /// Kamera akışı/patlaması yalnızca bu durumda mümkündür.
  bool get cameraAllowed =>
      power == PowerState.active && effective != OperatingMode.home;

  @override
  bool operator ==(Object other) =>
      other is ModeState &&
      other.userMode == userMode &&
      other.overrideKind == overrideKind &&
      other.power == power &&
      other.effective == effective &&
      other.cause == cause;

  @override
  int get hashCode =>
      Object.hash(userMode, overrideKind, power, effective, cause);

  @override
  String toString() =>
      'ModeState(user: $userMode, override: $overrideKind, power: $power, '
      'effective: $effective, cause: $cause)';
}
