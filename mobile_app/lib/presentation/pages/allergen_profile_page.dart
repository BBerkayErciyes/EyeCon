import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/settings/user_settings_controller.dart';
import '../../domain/services/allergen_labels.dart';

/// "Alerjenlerim": one checkbox per allergen, Turkish name as the label, so the
/// screen reader says e.g. "süt, seçili". Every change is saved at once.
class AllergenProfilePage extends ConsumerWidget {
  const AllergenProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref
        .watch(userSettingsControllerProvider.select((s) => s.allergenProfile))
        .toSet();

    return Scaffold(
      appBar: AppBar(title: const Text('Alerjenlerim')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Seçtiğiniz alerjenler ürün bilgisinde öne çıkarılır. '
                'Bu bir garanti değildir; etiketi her zaman kontrol edin.',
                style: Theme.of(context).textTheme.bodyMedium,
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
        ),
      ),
    );
  }
}
