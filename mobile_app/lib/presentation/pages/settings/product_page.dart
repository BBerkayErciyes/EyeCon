import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/product_providers.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../domain/localization/app_language.dart';
import '../../widgets/confirm_delete_dialog.dart';
import '../../widgets/eyecon_components.dart';
import '../../widgets/settings_parts.dart';
import '../allergen_profile_page.dart';

/// E5.5 Ürün bilgisi: the optional lookup, the user's allergens and the Open
/// Food Facts attribution (ODbL / CC BY-SA require it).
class ProductPage extends ConsumerWidget {
  const ProductPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configured = ref.watch(productLookupConfiguredProvider);
    final settings = ref.watch(userSettingsControllerProvider);

    return SettingsScaffold(
      title: tr(
        'Ürün bilgisi ve alerjenler',
        'Product information and allergens',
      ),
      children: [
        SettingsSwitch(
          title: tr('Ürün bilgisi sorgusu', 'Product information lookup'),
          description: configured
              ? tr(
                  'İnternet gerekir. Barkod okununca ürün adını ve alerjen '
                      "bilgisini söyler. Barkod numarası Open Food Facts'e "
                      'gönderilir.',
                  'Needs internet. When a barcode is read, says the product '
                      'name and allergen information. The barcode number is '
                      'sent to Open Food Facts.',
                )
              : tr(
                  'İletişim adresi yapılandırılmadı. Bu özellik kullanılamıyor.',
                  'No contact address is configured. This feature cannot be used.',
                ),
          value: configured && settings.productLookupEnabled,
          onChanged: configured ? (on) => _toggle(context, ref, on) : null,
        ),
        EyeConNavRow(
          icon: Icons.no_food,
          title: tr('Alerjenlerim', 'My allergens'),
          value: settings.allergenProfile.isEmpty
              ? tr('Seçili alerjen yok', 'No allergens selected')
              : tr(
                  '${settings.allergenProfile.length} alerjen seçili',
                  '${settings.allergenProfile.length} allergens selected',
                ),
          onTap: () => openPage(context, const AllergenProfilePage()),
        ),
        Text(
          tr(
            'Ürün verisi: Open Food Facts (openfoodfacts.org), ODbL '
                'lisansı; içerik CC BY-SA. Veri topluluk kaynaklıdır.',
            'Product data: Open Food Facts (openfoodfacts.org), ODbL license; content CC BY-SA. The data is community sourced.',
          ),
        ),
      ],
    );
  }

  /// Turning it on asks first: the barcode number goes to a third party.
  Future<void> _toggle(BuildContext context, WidgetRef ref, bool on) async {
    final controller = ref.read(userSettingsControllerProvider.notifier);

    if (on &&
        !await confirmAction(
          context,
          title: tr('Ürün bilgisi sorgusu', 'Product information lookup'),
          message: tr(
            "Barkod numarası Open Food Facts'e gönderilir. Kişisel veri "
                'gönderilmez. İnternet gerekir. Veri topluluk kaynaklıdır.',
            'The barcode number is sent to Open Food Facts. No personal data is sent. Needs internet. The data is community sourced.',
          ),
          confirmLabel: tr('Aç', 'Turn on'),
        )) {
      return;
    }

    await controller.setProductLookupEnabled(on);
  }
}
