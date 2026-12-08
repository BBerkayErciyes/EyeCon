import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/settings/user_settings_controller.dart';
import '../../domain/services/allergen_labels.dart';
import '../../domain/localization/app_language.dart';
import '../widgets/settings_parts.dart';

/// "Alerjenlerim": one checkbox per allergen, Turkish name as the label, so the
/// screen reader says e.g. "süt, seçili". Every change is saved at once.
class AllergenProfilePage extends ConsumerWidget {
  const AllergenProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref
        .watch(userSettingsControllerProvider.select((s) => s.allergenProfile))
        .toSet();

    return SettingsScaffold(
      title: tr('Alerjenlerim', 'My allergens'),
      children: [
        Text(
          tr(
            'Seçtiğiniz alerjenler ürün bilgisinde öne çıkarılır. '
                'Bu bir garanti değildir; etiketi her zaman kontrol edin.',
            'The allergens you select are highlighted in product information. This is not a guarantee; always check the label.',
          ),
        ),
        for (final entry in kAllergenLabelsTr.entries)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(entry.value),
            value: selected.contains(entry.key),
            onChanged: (on) {
              // Latest saved state, so quick successive taps do not lose one.
              final next = {
                ...ref.read(userSettingsControllerProvider).allergenProfile,
              };

              if (on ?? false) {
                next.add(entry.key);
              } else {
                next.remove(entry.key);
              }

              ref
                  .read(userSettingsControllerProvider.notifier)
                  .setAllergenProfile(next.toList());
            },
          ),
      ],
    );
  }
}
