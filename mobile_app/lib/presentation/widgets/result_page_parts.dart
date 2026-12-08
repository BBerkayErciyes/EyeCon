import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../domain/entities/persistence.dart';
import '../../domain/localization/app_language.dart';
import 'eyecon_components.dart';

/// Pieces shared by the result screens (Nesne tanıma, Metin ve barkod).

/// True when the screen was opened above another one; false in a phone/mock
/// tab, where the bottom bar leads home.
bool isPushedScreen(BuildContext context) =>
    ModalRoute.of(context)?.canPop ?? false;

/// "gözlükten" / "telefondan"; null when the trigger says nothing reliable.
String? recognitionSource(RecognitionTrigger? trigger) => switch (trigger) {
  RecognitionTrigger.buttonSingle ||
  RecognitionTrigger.buttonDouble => tr('gözlükten', 'from the glasses'),
  RecognitionTrigger.ui => tr('telefondan', 'from the phone'),
  RecognitionTrigger.saver || RecognitionTrigger.full || null => null,
};

class ScreenBackButton extends StatelessWidget {
  /// What the screen reader says.
  final String? label;

  const ScreenBackButton({super.key, this.label});

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: MergeSemantics(
      child: Semantics(
        label: label ?? tr('Geri, Ana ekran', 'Back, Home'),
        child: TextButton.icon(
          style: TextButton.styleFrom(
            minimumSize: const Size.square(EyeConTargets.min),
          ),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back),
          label: ExcludeSemantics(child: Text(tr('Geri', 'Back'))),
        ),
      ),
    ),
  );
}

class GoHomeButton extends StatelessWidget {
  const GoHomeButton({super.key});

  @override
  Widget build(BuildContext context) => EyeConButton(
    label: tr('Ana ekrana dön', 'Go to home'),
    icon: Icons.home,
    onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
  );
}

/// The screen title, which also names the route for the screen reader.
class ScreenTitle extends StatelessWidget {
  final String text;

  const ScreenTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    namesRoute: true,
    child: EyeConHeading(text, screenTitle: true),
  );
}

/// Action buttons one under the other, with the required gap.
class ActionColumn extends StatelessWidget {
  final List<Widget> actions;

  const ActionColumn(this.actions, {super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: EyeConSpace.s),
      for (final action in actions)
        Padding(
          padding: const EdgeInsets.only(bottom: EyeConSpace.betweenTargets),
          child: action,
        ),
    ],
  );
}
