import 'dart:async';

import '../../app/app_version.dart';
import '../../app/providers/background_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/mode_providers.dart';
import '../../app/providers/persistence_providers.dart';
import '../../app/providers/product_providers.dart';
import '../../application/onboarding/onboarding_controller.dart';
import '../widgets/mode_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/settings/device_pairing_controller.dart';
import '../../application/settings/user_settings_controller.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/ports/background_ports.dart';
import '../../domain/services/wifi_credentials.dart';
import '../widgets/big_button.dart';
import '../widgets/confirm_delete_dialog.dart';
import '../widgets/connection_test_button.dart';
import 'allergen_profile_page.dart';
import 'diagnostics_page.dart';
import '../../domain/localization/app_language.dart';

/// Konuşma hızı, ses düzeyi, titreşim şiddeti ve acil durum kişisi.
/// Her denetim ekran okuyucu için etiketlidir; kaydırıcılar bırakıldığında
/// kaydedilir.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _number = TextEditingController();
  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _passphrase = TextEditingController();

  /// Kaydırıcı sürüklenirken gösterilen değerler (bırakılınca kaydedilir).
  double? _rate;
  double? _volume;
  double? _haptic;

  /// Consecutive taps on the version line; reset 2 s after the last tap.
  int _versionTaps = 0;
  Timer? _versionTimer;

  String? _numberError;
  String? _ssidError;
  String? _passphraseError;

  @override
  void initState() {
    super.initState();

    final settings = ref.read(userSettingsControllerProvider);

    _name.text = settings.emergencyName;
    _number.text = settings.emergencyNumber;
    _ssid.text = ref.read(devicePairingControllerProvider).ssid ?? '';
  }

  @override
  void dispose() {
    _versionTimer?.cancel();
    _name.dispose();
    _number.dispose();
    _ssid.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _onVersionTap() async {
    _versionTimer?.cancel();
    _versionTimer = Timer(const Duration(seconds: 2), () => _versionTaps = 0);
    _versionTaps++;

    if (_versionTaps < 7) return;

    _versionTaps = 0;
    _versionTimer?.cancel();

    final settings = ref.read(userSettingsControllerProvider);

    if (!settings.developerMode) await _controller.setDeveloperMode(true);
  }

  DevicePairingController get _pairing =>
      ref.read(devicePairingControllerProvider.notifier);

  UserSettingsController get _controller =>
      ref.read(userSettingsControllerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    // Depodan geç gelen ya da silinen kişi alanlara yansıtılır.
    ref.listen(userSettingsControllerProvider, (previous, next) {
      if (previous?.emergencyName != next.emergencyName &&
          _name.text != next.emergencyName) {
        _name.text = next.emergencyName;
      }

      if (previous?.emergencyNumber != next.emergencyNumber &&
          _number.text != next.emergencyNumber) {
        _number.text = next.emergencyNumber;
      }
    });

    ref.listen(devicePairingControllerProvider, (previous, next) {
      if (previous?.ssid != next.ssid &&
          next.ssid != null &&
          _ssid.text != next.ssid) {
        _ssid.text = next.ssid!;
      }
    });

    final settings = ref.watch(userSettingsControllerProvider);
    final pairing = ref.watch(devicePairingControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Ayarlar')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _languageTile(context, settings),
            const SizedBox(height: 16),
            // Başlık ilk kaydırıcıyla tek durak.
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, 'Ses ve titreşim'),
                  _SliderTile(
                    label: 'Konuşma hızı',
                    value: _rate ?? settings.ttsRate,
                    min: UserSettingsController.minRate,
                    max: UserSettingsController.maxRate,
                    divisions: 14,
                    display: (v) => '%${(v * 100).round()}',
                    spoken: (v) => 'yüzde ${(v * 100).round()}',
                    onChanged: (v) => setState(() => _rate = v),
                    onChangeEnd: (v) async {
                      await _controller.setSpeechRate(v);
                      setState(() => _rate = null);
                    },
                  ),
                ],
              ),
            ),
            _SliderTile(
              label: 'Ses düzeyi',
              value: _volume ?? settings.ttsVolume,
              min: 0,
              max: 1,
              divisions: 10,
              display: (v) => '%${(v * 100).round()}',
              spoken: (v) => 'yüzde ${(v * 100).round()}',
              onChanged: (v) => setState(() => _volume = v),
              onChangeEnd: (v) async {
                await _controller.setVolume(v);
                setState(() => _volume = null);
              },
            ),
            _SliderTile(
              label: 'Titreşim şiddeti',
              value: _haptic ?? settings.hapticIntensity.toDouble(),
              min: UserSettingsController.minHaptic.toDouble(),
              max: UserSettingsController.maxHaptic.toDouble(),
              divisions: 9,
              display: (v) => '%${v.round()}',
              spoken: (v) => 'yüzde ${v.round()}',
              onChanged: (v) => setState(() => _haptic = v),
              onChangeEnd: (v) async {
                await _controller.setHapticIntensity(v.round());
                setState(() => _haptic = null);
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _controller.previewSpeech,
              icon: const Icon(Icons.volume_up),
              label: const Text('Örnek konuş'),
            ),
            const SizedBox(height: 24),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, 'Görünüm'),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Yüksek karşıtlık'),
                    subtitle: const Text(
                      'Renkleri daha belirgin yapar. Kapalıyken telefonun '
                      'yüksek karşıtlık ayarını izler.',
                    ),
                    // Kullanıcı seçmediyse sistem ayarı gösterilir.
                    value:
                        settings.highContrast ??
                        MediaQuery.highContrastOf(context),
                    onChanged: _controller.setHighContrast,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _sectionTitle(context, 'Çalışma modu'),
            const ModeSelector(),
            const SizedBox(height: 16),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, 'Gözlük'),
                  Text(
                    'Gözlüğün Wi-Fi ağ adı (EyeCon-XXXX) ve parolası. Gözlüğün '
                    'üzerindeki etikette yazar. Parola yalnızca telefonun güvenli '
                    'deposunda saklanır.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ssid,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Gözlük ağ adı (SSID)',
                hintText: 'EyeCon-A1B2',
                errorText: _ssidError,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_ssidError != null) setState(() => _ssidError = null);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passphrase,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Gözlük Wi-Fi parolası',
                helperText: pairing.hasPassphrase
                    ? 'Kayıtlı parola gizli tutuluyor.'
                    : null,
                errorText: _passphraseError,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_passphraseError != null) {
                  setState(() => _passphraseError = null);
                }
              },
            ),
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                pairing.isPaired
                    ? 'Kayıtlı gözlük: ${pairing.ssid}'
                    : 'Gözlük tanımlı değil. Gözlükle bağlanmak için bilgileri girin.',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 12),
            ConnectionTestButton(
              ssid: () => _ssid.text,
              passphrase: () => _passphrase.text,
            ),
            const SizedBox(height: 12),
            BigButton(
              label: 'Gözlüğü kaydet',
              icon: Icons.wifi,
              semanticsLabel:
                  'Gözlüğün ağ adını ve parolasını kaydet. Başlat\'a basınca bu ağa bağlanılır.',
              onPressed: _savePairing,
            ),
            if (pairing.isPaired) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _deletePairing,
                icon: const Icon(Icons.link_off),
                label: const Text('Gözlüğü sil'),
              ),
            ],
            const SizedBox(height: 24),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, 'Acil durum kişisi'),
                  Text(
                    'SOS (5 saniye basılı tutma) bu kişiyi arar. Android\'de arama '
                    'onaysız başlar; iPhone\'da arama ekranında onaylamanız gerekir.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Kişi adı',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _number,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'Telefon numarası',
                hintText: '+90 555 111 22 33',
                errorText: _numberError,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_numberError != null) setState(() => _numberError = null);
              },
            ),
            const SizedBox(height: 12),
            // Durum ve Kaydet düğmesi tek durak (durum değişince okunur).
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      settings.hasVerifiedContact
                          ? 'Onaylandı: '
                                '${settings.emergencyName.isEmpty ? 'Acil durum kişisi' : settings.emergencyName}'
                                ', ${settings.emergencyNumber}'
                          : 'Acil durum kişisi tanımlı değil. SOS arama yapamaz.',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  const _CallPermissionNotice(),
                  const SizedBox(height: 12),
                  BigButton(
                    label: 'Kaydet ve onayla',
                    icon: Icons.verified_user,
                    semanticsLabel:
                        'Acil durum kişisini kaydet ve onayla. SOS bu numarayı arar.',
                    onPressed: _saveContact,
                  ),
                ],
              ),
            ),
            if (settings.emergencyNumber.isNotEmpty) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _deleteContact,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Kişiyi sil'),
              ),
            ],
            const SizedBox(height: 24),
            // Wireframe UI-05 footer.
            const Text(
              'Bir kez ayarlanır; ekran okuyuculu kullanıcı ya da bir yardımcı tarafından.',
            ),
            const SizedBox(height: 24),
            _productSection(context, settings),
            const SizedBox(height: 24),
            const _BackgroundSection(),
            const SizedBox(height: 24),
            // Başlık ve tek denetimi tek durak (tek öğeli bölüm).
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, 'Kurulum'),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.replay),
                    label: const Text('Kurulumu yeniden çalıştır'),
                    onPressed: () async {
                      final navigator = Navigator.of(context);

                      await _controller.setOnboardingDone(false);
                      ref.invalidate(onboardingDoneProvider);
                      navigator.popUntil((route) => route.isFirst);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _versionAndDeveloperRows(context),
          ],
        ),
      ),
    );
  }

  /// "Ürün bilgisi": switch + explanation (one stop), allergen list entry and the
  /// Open Food Facts attribution (ODbL / CC BY-SA require it).
  Widget _productSection(BuildContext context, UserSettings settings) {
    final configured = ref.watch(productLookupConfiguredProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(context, 'Ürün bilgisi'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ürün bilgisi sorgusu'),
                subtitle: Text(
                  configured
                      ? 'Barkod okununca ürün adını ve alerjen bilgisini '
                            'söyler. İnternet gerekir; barkod numarası Open '
                            'Food Facts\'e gönderilir.'
                      : 'İletişim adresi yapılandırılmadı. Bu özellik '
                            'kullanılamıyor.',
                ),
                value: configured && settings.productLookupEnabled,
                onChanged: configured ? _toggleProductLookup : null,
              ),
            ],
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          minVerticalPadding: 12,
          title: const Text('Alerjenlerim'),
          subtitle: Text(
            settings.allergenProfile.isEmpty
                ? 'Seçili alerjen yok'
                : '${settings.allergenProfile.length} alerjen seçili',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const AllergenProfilePage(),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Ürün verisi: Open Food Facts (openfoodfacts.org), ODbL '
            'lisansı; içerik CC BY-SA. Veri topluluk kaynaklıdır.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }

  /// Turning it on asks first (the barcode number goes to a third party);
  /// "Vazgeç" has the initial focus. Turning it off needs no question.
  Future<void> _toggleProductLookup(bool on) async {
    if (!on) {
      await _controller.setProductLookupEnabled(false);
      return;
    }

    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ürün bilgisi sorgusu'),
        content: const Text(
          'Barkod numarası Open Food Facts\'e gönderilir. Kişisel veri '
          'gönderilmez. İnternet gerekir. Veri topluluk kaynaklıdır.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Aç'),
          ),
        ],
      ),
    );

    if (accepted ?? false) await _controller.setProductLookupEnabled(true);
  }

  /// Version line (7 taps open developer mode) and, only when developer options
  /// are available, the entry to the diagnostics screen. While hidden the version
  /// line is not a screen-reader stop.
  Widget _versionAndDeveloperRows(BuildContext context) {
    final visible = ref.watch(developerOptionsVisibleProvider);
    final version = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onVersionTap,
      child: SizedBox(
        height: 48,
        width: double.infinity,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Sürüm $appVersion',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        visible ? version : ExcludeSemantics(child: version),
        if (visible)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Geliştirici seçenekleri'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const DiagnosticsPage()),
            ),
          ),
      ],
    );
  }

  /// One screen-reader stop. The title is in both languages so it can be found
  /// from either one; each language is listed by its own name.
  Widget _languageTile(BuildContext context, UserSettings settings) {
    return MergeSemantics(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.language),
        title: const Text('Dil / Language'),
        subtitle: Text(settings.language.nativeName),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _chooseLanguage(settings.language),
      ),
    );
  }

  Future<void> _chooseLanguage(AppLanguage current) async {
    final chosen = await showDialog<AppLanguage>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Dil / Language'),
        children: [
          for (final language in AppLanguage.values)
            Semantics(
              selected: language == current,
              child: ListTile(
                title: Text(language.nativeName),
                trailing: language == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(context).pop(language),
              ),
            ),
        ],
      ),
    );

    if (chosen != null) await _controller.setLanguage(chosen);
  }

  Widget _sectionTitle(BuildContext context, String text) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Container(
              width: 6,
              height: 24,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteContact() async {
    final ok = await confirmDelete(
      context,
      title: 'Acil durum kişisi silinsin mi?',
      message:
          'Kişi silinirse SOS arama yapamaz. Yeni bir kişi kaydedene kadar '
          'acil durum araması çalışmaz.',
    );

    if (ok) await _controller.clearEmergencyContact();
  }

  Future<void> _deletePairing() async {
    final ok = await confirmDelete(
      context,
      title: 'Gözlük silinsin mi?',
      message:
          'Kayıtlı gözlük ağı ve parolası bu telefondan silinir. Yeniden '
          'bağlanmak için ağ adını ve parolayı tekrar girmeniz gerekir.',
    );

    if (!ok) return;

    await _pairing.forget();
    _ssid.clear();
    _passphrase.clear();
  }

  Future<void> _savePairing() async {
    final errors = await _pairing.save(
      ssid: _ssid.text,
      passphrase: _passphrase.text,
    );

    if (!mounted) return;

    setState(() {
      _ssidError = switch (errors.ssid) {
        WifiCredentialError.emptySsid => 'Gözlüğün ağ adını girin.',
        WifiCredentialError.ssidTooLong => 'Ağ adı en fazla 32 bayt olabilir.',
        _ => null,
      };
      _passphraseError = switch (errors.passphrase) {
        WifiCredentialError.passphraseLength =>
          'Parola 8 ile 63 karakter arasında olmalı.',
        WifiCredentialError.passphraseCharacters =>
          'Parola yalnızca ASCII karakterler içerebilir.',
        _ => null,
      };
    });

    // Parola alanı kayıttan sonra temizlenir; değer yalnızca güvenli depoda kalır.
    if (errors.ssid == null && errors.passphrase == null) _passphrase.clear();
  }

  Future<void> _saveContact() async {
    final number = _number.text.trim();
    final name = _name.text.trim();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        // Names the dialog route, so a screen reader announces the title when
        // it opens (the default is a generic "Alert").
        semanticLabel: 'Kişi kaydedilsin mi?',
        title: const Text('Kişi kaydedilsin mi?'),
        content: Text(
          '${name.isEmpty ? 'Bu numara' : name} ($number) acil durum kişisi '
          'olarak kaydedilecek. SOS gönderildiğinde aranacak.',
        ),
        actions: [
          // Saving a person is persistent and privacy sensitive: the safe
          // choice has the initial focus, so an accidental double tap cancels.
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Evet, kaydet'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await _controller.saveEmergencyContact(
      name: name,
      number: number,
    );

    if (!mounted) return;

    setState(() {
      _numberError = switch (result) {
        ContactSaveResult.invalidNumber =>
          'Geçerli bir telefon numarası girin.',
        ContactSaveResult.failed => UserSettingsController.saveFailedMessage,
        ContactSaveResult.saved => null,
      };
    });
  }
}

class _SliderTile extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double value) display;

  /// How a screen reader says the value (yüzde 80).
  final String Function(double value) spoken;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _SliderTile({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.display,
    required this.spoken,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text(
              '$label: ${display(value)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          // Etiket ve değer tek düğümde ("Konuşma hızı, yüzde 65"); artır/azalt
          // hareketleri kaydırıcıda kalır.
          MergeSemantics(
            child: Semantics(
              label: label,
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: divisions,
                // Değer kutusu yok: değer yukarıdaki metinde canlı görünür;
                // `label` ekran okuyucuya ikinci bir "%65" eklerdi.
                semanticFormatterCallback: spoken,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Arka planda çalışma": pil kısıtlaması durumu ve sistem pil ayarına giden
/// düğme. Muafiyet kendiliğinden istenmez; yalnızca kullanıcı düğmeye basınca
/// sistem penceresi açılır.
class _BackgroundSection extends ConsumerStatefulWidget {
  const _BackgroundSection();

  @override
  ConsumerState<_BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends ConsumerState<_BackgroundSection> {
  BatteryOptimization? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final status = await ref
        .read(batteryOptimizationProvider)
        .optimizationStatus();

    if (mounted) setState(() => _status = status);
  }

  Future<void> _open() async {
    await ref.read(batteryOptimizationProvider).requestExemption();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final text = switch (status) {
      BatteryOptimization.exempt =>
        'Pil kısıtlaması kapalı. Ekran kapalıyken de çalışır.',
      BatteryOptimization.notRequired => 'Bu telefonda ek pil ayarı gerekmez.',
      BatteryOptimization.restricted =>
        'Pil kısıtlaması açık. Ekran kapalıyken uygulama durabilir; '
            'kısıtlamayı kaldırmanız önerilir.',
      null => 'Pil durumu okunuyor.',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              'Arka planda çalışma',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
        Text(text),
        const SizedBox(height: 8),
        if (status == BatteryOptimization.restricted)
          OutlinedButton.icon(
            onPressed: _open,
            icon: const Icon(Icons.battery_saver),
            label: const Text('Pil ayarını aç'),
          ),
      ],
    );
  }
}

/// Persistent warning under the contact status: a verified contact exists but
/// CALL_PHONE is missing, so SOS cannot place the call. Re-asks the permission
/// once when the screen first becomes visible (unless the system will not
/// show the dialog any more), and offers the app settings when it will not.
class _CallPermissionNotice extends ConsumerStatefulWidget {
  const _CallPermissionNotice();

  @override
  ConsumerState<_CallPermissionNotice> createState() =>
      _CallPermissionNoticeState();
}

class _CallPermissionNoticeState extends ConsumerState<_CallPermissionNotice>
    with WidgetsBindingObserver {
  static const String warning = 'Acil durum araması için telefon izni gerekli.';

  bool? _hasPermission;
  bool _permanent = false;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Tabs are built eagerly (offstage): ask only once the screen is shown.
    if (!_asked && TickerMode.valuesOf(context).enabled) {
      _asked = true;
      unawaited(_reask());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  /// System dialog only (no speech): skipped without a verified contact, with
  /// the permission granted, or when the system will not ask any more.
  Future<void> _reask() async {
    try {
      final call = ref.read(emergencyCallPortProvider);
      // The repository, not the notifier: the notifier may still be loading.
      final verified = (await ref.read(settingsRepositoryProvider).load())
          .hasVerifiedContact;

      if (verified &&
          !await call.hasPermission() &&
          !await ref
              .read(permissionSettingsProvider)
              .isPermanentlyDenied(AppPermission.callPhone)) {
        await call.prepare();
      }
    } catch (_) {
      // The notice below still tells the user.
    }

    await _refresh();
  }

  Future<void> _refresh() async {
    var has = true;
    var permanent = false;

    try {
      has = await ref.read(emergencyCallPortProvider).hasPermission();

      if (!has) {
        permanent = await ref
            .read(permissionSettingsProvider)
            .isPermanentlyDenied(AppPermission.callPhone);
      }
    } catch (_) {
      // Unknown: show nothing rather than a wrong warning.
    }

    if (mounted) {
      setState(() {
        _hasPermission = has;
        _permanent = permanent;
      });
    }
  }

  Future<void> _fix() async {
    if (_permanent) {
      await ref.read(permissionSettingsProvider).openAppSettings();
    } else {
      await ref.read(emergencyCallPortProvider).prepare();
    }

    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final verified = ref.watch(
      userSettingsControllerProvider.select((s) => s.hasVerifiedContact),
    );

    ref.listen(
      userSettingsControllerProvider.select((s) => s.hasVerifiedContact),
      (previous, next) {
        if (previous != next) unawaited(_refresh());
      },
    );

    if (!verified || _hasPermission != false) return const SizedBox.shrink();

    final action = _permanent ? 'Ayarları aç' : 'İzin ver';

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            label: warning,
            child: ExcludeSemantics(
              child: Text(
                warning,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _fix,
            child: Semantics(
              label: _permanent
                  ? 'Ayarları aç. Telefon iznini uygulama ayarlarından verin.'
                  : 'Telefon iznini ver',
              excludeSemantics: true,
              child: Text(action),
            ),
          ),
        ],
      ),
    );
  }
}
