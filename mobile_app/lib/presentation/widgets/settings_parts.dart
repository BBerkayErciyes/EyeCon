import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../domain/localization/app_language.dart';
import 'result_page_parts.dart';

/// Pieces shared by the Settings pages (E5).

Future<void> openPage(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// "1,3 kat": the engine's 0.5 is the normal speed.
String speechRateText(double rate) {
  final times = (rate * 2).toStringAsFixed(1);

  return tr('${times.replaceAll('.', ',')} kat', '$times times');
}

/// A Settings page: back button, title, then [children] one under the other.
class SettingsScaffold extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const SettingsScaffold({
    super.key,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(EyeConSpace.screen),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isPushedScreen(context))
              ScreenBackButton(label: tr('Geri', 'Back')),
            ScreenTitle(title),
            ...children,
          ],
        ),
      ),
    ),
  );
}

/// A switch with its explanation: one stop, the whole row can be tapped.
class SettingsSwitch extends StatelessWidget {
  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const SettingsSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.description,
  });

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(EyeConShapes.control),
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: EyeConSpace.xs),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(EyeConShapes.control),
        border: Border.all(
          color: Theme.of(context).colorScheme.outline,
          width: EyeConStroke.border,
        ),
      ),
      child: SwitchListTile(
        shape: shape,
        title: Text(title, style: Theme.of(context).textTheme.titleMedium),
        subtitle: description == null ? null : Text(description!),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// A labelled slider: one stop ("Konuşma hızı, 1,3 kat").
class SettingsSlider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double value) display;

  /// How a screen reader says the value (yüzde 80).
  final String Function(double value) spoken;

  /// Explanation under the slider; read with the slider, not as its own stop.
  final String? hint;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const SettingsSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.display,
    required this.spoken,
    required this.onChanged,
    required this.onChangeEnd,
    this.hint,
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
              hint: hint,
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
          if (hint != null)
            ExcludeSemantics(
              child: Text(hint!, style: Theme.of(context).textTheme.bodyMedium),
            ),
        ],
      ),
    );
  }
}

/// A text field with its label above it: a label inside the field is one line
/// and gets cut at large text sizes. The screen reader hears it as the field's
/// own name.
class SettingsField extends StatelessWidget {
  final String label;
  final TextField field;

  const SettingsField({super.key, required this.label, required this.field});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(label, style: Theme.of(context).textTheme.titleMedium),
        ),
        const SizedBox(height: EyeConSpace.xs),
        Semantics(label: label, child: field),
      ],
    );
  }
}
