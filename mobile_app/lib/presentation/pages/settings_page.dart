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
      appBar: AppBar(title: Text(tr('Ayarlar', 'Settings'))),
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
                  _sectionTitle(
                    context,
                    tr('Ses ve titreşim', 'Sound and vibration'),
                  ),
                  _SliderTile(
                    label: tr('Konuşma hızı', 'Speech speed'),
                    value: _rate ?? settings.ttsRate,
                    min: UserSettingsController.minRate,
                    max: UserSettingsController.maxRate,
                    divisions: 14,
                    display: (v) => percentText((v * 100).round()),
                    spoken: (v) => tr(
                      'yüzde ${(v * 100).round()}',
                      '${(v * 100).round()} percent',
                    ),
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
              label: tr('Ses düzeyi', 'Volume'),
              value: _volume ?? settings.ttsVolume,
              min: 0,
              max: 1,
              divisions: 10,
              display: (v) => percentText((v * 100).round()),
              spoken: (v) => tr(
                'yüzde ${(v * 100).round()}',
                '${(v * 100).round()} percent',
              ),
              onChanged: (v) => setState(() => _volume = v),
              onChangeEnd: (v) async {
                await _controller.setVolume(v);
                setState(() => _volume = null);
              },
            ),
            _SliderTile(
              label: tr('Titreşim şiddeti', 'Vibration strength'),
              value: _haptic ?? settings.hapticIntensity.toDouble(),
              min: UserSettingsController.minHaptic.toDouble(),
              max: UserSettingsController.maxHaptic.toDouble(),
              divisions: 9,
              display: (v) => percentText(v.round()),
              spoken: (v) => tr('yüzde ${v.round()}', '${v.round()} percent'),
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
              label: Text(tr('Örnek konuş', 'Play sample')),
            ),
            const SizedBox(height: 24),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, tr('Görünüm', 'Appearance')),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Yüksek karşıtlık', 'High contrast')),
                    subtitle: Text(
                      tr(
                        'Renkleri daha belirgin yapar. Kapalıyken telefonun '
                            'yüksek karşıtlık ayarını izler.',
                        'Makes colors stronger. When off, follows the phone\'s high contrast setting.',
                      ),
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
            _sectionTitle(context, tr('Çalışma modu', 'Operating mode')),
            const ModeSelector(),
            const SizedBox(height: 16),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(context, tr('Gözlük', 'Glasses')),
                  Text(
                    tr(
                      'Gözlüğün Wi-Fi ağ adı (EyeCon-XXXX) ve parolası. Gözlüğün '
                          'üzerindeki etikette yazar. Parola yalnızca telefonun güvenli '
                          'deposunda saklanır.',
                      'The Wi-Fi name (EyeCon-XXXX) and password of the glasses. They are on the label on the glasses. The password is kept only in the phone\'s secure storage.',
                    ),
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
                labelText: tr(
                  'Gözlük ağ adı (SSID)',
                  'Glasses network name (SSID)',
                ),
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
                labelText: tr(
                  'Gözlük Wi-Fi parolası',
                  'Glasses Wi-Fi password',
                ),
                helperText: pairing.hasPassphrase
                    ? tr(
                        'Kayıtlı parola gizli tutuluyor.',
                        'The saved password is hidden.',
                      )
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
                    ? tr(
                        'Kayıtlı gözlük: ${pairing.ssid}',
                        'Saved glasses: ${pairing.ssid}',
                      )
                    : tr(
                        'Gözlük tanımlı değil. Gözlükle bağlanmak için bilgileri girin.',
                        'No glasses set up. Enter the details to connect to your glasses.',
                      ),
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
              label: tr('Gözlüğü kaydet', 'Save glasses'),
              icon: Icons.wifi,
              semanticsLabel: tr(
                'Gözlüğün ağ adını ve parolasını kaydet. Başlat\'a basınca bu ağa bağlanılır.',
                'Save the network name and password of the glasses. The phone joins this network when you press Start.',
              ),
              onPressed: _savePairing,
            ),
            if (pairing.isPaired) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _deletePairing,
                icon: const Icon(Icons.link_off),
                label: Text(tr('Gözlüğü sil', 'Delete glasses')),
              ),
            ],
            const SizedBox(height: 24),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(
                    context,
                    tr('Acil durum kişisi', 'Emergency contact'),
                  ),
                  Text(
                    tr(
                      'SOS (5 saniye basılı tutma) bu kişiyi arar. Android\'de arama '
                          'onaysız başlar; iPhone\'da arama ekranında onaylamanız gerekir.',
                      'SOS (hold for 5 seconds) calls this person. On Android the call starts without confirmation; on iPhone you confirm it on the call screen.',
                    ),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: tr('Kişi adı', 'Contact name'),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _number,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: tr('Telefon numarası', 'Phone number'),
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
                          ? tr(
                              'Onaylandı: '
                                  '${settings.emergencyName.isEmpty ? 'Acil durum kişisi' : settings.emergencyName}'
                                  ', ${settings.emergencyNumber}',
                              'Confirmed: ${settings.emergencyName.isEmpty ? 'Emergency contact' : settings.emergencyName}, ${settings.emergencyNumber}',
                            )
                          : tr(
                              'Acil durum kişisi tanımlı değil. SOS arama yapamaz.',
                              'No emergency contact set. SOS cannot call.',
                            ),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  const _CallPermissionNotice(),
                  const SizedBox(height: 12),
                  BigButton(
                    label: tr('Kaydet ve onayla', 'Save and confirm'),
                    icon: Icons.verified_user,
                    semanticsLabel: tr(
                      'Acil durum kişisini kaydet ve onayla. SOS bu numarayı arar.',
                      'Save and confirm the emergency contact. SOS calls this number.',
                    ),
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
                label: Text(tr('Kişiyi sil', 'Delete contact')),
              ),
            ],
            const SizedBox(height: 24),
            // Wireframe UI-05 footer.
            Text(
              tr(
                'Bir kez ayarlanır; ekran okuyuculu kullanıcı ya da bir yardımcı tarafından.',
                'Set up once, by a screen reader user or a helper.',
              ),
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
                  _sectionTitle(context, tr('Kurulum', 'Setup')),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.replay),
                    label: Text(
                      tr('Kurulumu yeniden çalıştır', 'Run setup again'),
                    ),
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
              _sectionTitle(context, tr('Ürün bilgisi', 'Product information')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tr('Ürün bilgisi sorgusu', 'Product information lookup'),
                ),
                subtitle: Text(
                  configured
                      ? tr(
                          'Barkod okununca ürün adını ve alerjen bilgisini '
                              'söyler. İnternet gerekir; barkod numarası Open '
                              'Food Facts\'e gönderilir.',
                          'When a barcode is read, says the product name and allergen information. Needs internet; the barcode number is sent to Open Food Facts.',
                        )
                      : tr(
                          'İletişim adresi yapılandırılmadı. Bu özellik '
                              'kullanılamıyor.',
                          'No contact address is configured. This feature cannot be used.',
                        ),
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
          title: Text(tr('Alerjenlerim', 'My allergens')),
          subtitle: Text(
            settings.allergenProfile.isEmpty
                ? tr('Seçili alerjen yok', 'No allergens selected')
                : tr(
                    '${settings.allergenProfile.length} alerjen seçili',
                    '${settings.allergenProfile.length} allergens selected',
                  ),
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
            tr(
              'Ürün verisi: Open Food Facts (openfoodfacts.org), ODbL '
                  'lisansı; içerik CC BY-SA. Veri topluluk kaynaklıdır.',
              'Product data: Open Food Facts (openfoodfacts.org), ODbL license; content CC BY-SA. The data is community sourced.',
            ),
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
        title: Text(tr('Ürün bilgisi sorgusu', 'Product information lookup')),
        content: Text(
          tr(
            'Barkod numarası Open Food Facts\'e gönderilir. Kişisel veri '
                'gönderilmez. İnternet gerekir. Veri topluluk kaynaklıdır.',
            'The barcode number is sent to Open Food Facts. No personal data is sent. Needs internet. The data is community sourced.',
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Vazgeç', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Aç', 'Turn on')),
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
            tr('Sürüm $appVersion', 'Version $appVersion'),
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
            title: Text(tr('Geliştirici seçenekleri', 'Developer options')),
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
                color: theme.colorScheme.primary,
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
      title: tr(
        'Acil durum kişisi silinsin mi?',
        'Delete the emergency contact?',
      ),
      message: tr(
        'Kişi silinirse SOS arama yapamaz. Yeni bir kişi kaydedene kadar '
            'acil durum araması çalışmaz.',
        'If you delete the contact, SOS cannot call. Emergency calling stays off until you save a new contact.',
      ),
    );

    if (ok) await _controller.clearEmergencyContact();
  }

  Future<void> _deletePairing() async {
    final ok = await confirmDelete(
      context,
      title: tr('Gözlük silinsin mi?', 'Delete the glasses?'),
      message: tr(
        'Kayıtlı gözlük ağı ve parolası bu telefondan silinir. Yeniden '
            'bağlanmak için ağ adını ve parolayı tekrar girmeniz gerekir.',
        'The saved glasses network and password are removed from this phone. To reconnect you must enter both again.',
      ),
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
        WifiCredentialError.emptySsid => tr(
          'Gözlüğün ağ adını girin.',
          'Enter the network name of the glasses.',
        ),
        WifiCredentialError.ssidTooLong => tr(
          'Ağ adı en fazla 32 bayt olabilir.',
          'The network name can be at most 32 bytes.',
        ),
        _ => null,
      };
      _passphraseError = switch (errors.passphrase) {
        WifiCredentialError.passphraseLength => tr(
          'Parola 8 ile 63 karakter arasında olmalı.',
          'The password must be 8 to 63 characters.',
        ),
        WifiCredentialError.passphraseCharacters => tr(
          'Parola yalnızca ASCII karakterler içerebilir.',
          'The password can contain ASCII characters only.',
        ),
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
        semanticLabel: tr('Kişi kaydedilsin mi?', 'Save this contact?'),
        title: Text(tr('Kişi kaydedilsin mi?', 'Save this contact?')),
        content: Text(
          tr(
            '${name.isEmpty ? 'Bu numara' : name} ($number) acil durum kişisi '
                'olarak kaydedilecek. SOS gönderildiğinde aranacak.',
            '${name.isEmpty ? 'This number' : name} ($number) will be saved as the emergency contact and called when SOS is sent.',
          ),
        ),
        actions: [
          // Saving a person is persistent and privacy sensitive: the safe
          // choice has the initial focus, so an accidental double tap cancels.
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Vazgeç', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Evet, kaydet', 'Yes, save')),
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
        ContactSaveResult.invalidNumber => tr(
          'Geçerli bir telefon numarası girin.',
          'Enter a valid phone number.',
        ),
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
      BatteryOptimization.exempt => tr(
        'Pil kısıtlaması kapalı. Ekran kapalıyken de çalışır.',
        'Battery restriction is off. The app also works with the screen off.',
      ),
      BatteryOptimization.notRequired => tr(
        'Bu telefonda ek pil ayarı gerekmez.',
        'This phone needs no extra battery setting.',
      ),
      BatteryOptimization.restricted => tr(
        'Pil kısıtlaması açık. Ekran kapalıyken uygulama durabilir; '
            'kısıtlamayı kaldırmanız önerilir.',
        'Battery restriction is on. The app may stop with the screen off; removing the restriction is recommended.',
      ),
      null => tr('Pil durumu okunuyor.', 'Reading battery status.'),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              tr('Arka planda çalışma', 'Running in the background'),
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
            label: Text(tr('Pil ayarını aç', 'Open battery setting')),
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
  static String get warning => tr(
    'Acil durum araması için telefon izni gerekli.',
    'Phone permission is needed for emergency calls.',
  );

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

    final action = _permanent
        ? tr('Ayarları aç', 'Open settings')
        : tr('İzin ver', 'Allow');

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
                  ? tr(
                      'Ayarları aç. Telefon iznini uygulama ayarlarından verin.',
                      'Open settings. Grant the phone permission in the app settings.',
                    )
                  : tr('Telefon iznini ver', 'Grant phone permission'),
              excludeSemantics: true,
              child: Text(action),
            ),
          ),
        ],
      ),
    );
  }
}
