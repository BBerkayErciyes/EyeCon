import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../app/app_theme.dart';
import '../../domain/entities/app_appearance.dart';
import '../../domain/localization/app_language.dart';

/// Shared building blocks of the redesigned screens (UI step 5).
///
/// Rules every component follows:
/// - the screen-reader label is the visible text (no hidden wording);
/// - icons are decorative and hidden from the screen reader;
/// - every tappable item is at least [EyeConTargets.min] high;
/// - status is never shown by colour alone: an icon and a word go with it.

/// Screen-originated feedback ("Kaydedildi", "Numara geçersiz") goes ONLY
/// through the screen reader, never through the app's own speech
/// (single-channel rule, UI step 3). Events from the glasses use the speech
/// queue instead and must not call this.
Future<void> announceToScreenReader(BuildContext context, String message) {
  final view = View.of(context);

  return SemanticsService.sendAnnouncement(
    view,
    message,
    Directionality.of(context),
  );
}

enum EyeConButtonKind {
  /// Blue fill: the main action of a screen.
  primary,

  /// Outline on the surface: every other action.
  secondary,
}

enum EyeConButtonSize {
  /// 56 dp, for rows and dialogs.
  regular(EyeConTargets.min),

  /// 72 dp, full width: main actions.
  action(EyeConTargets.action),

  /// 96 dp, full width: Başlat / Durdur, "Tekrar oku".
  critical(EyeConTargets.critical);

  final double height;

  const EyeConButtonSize(this.height);
}

/// Full-width button with an icon and a text label.
///
/// [hint] is read after the label only when the result of the action is not
/// obvious from the label (for example "Gözlükteki tek basışla aynı işi
/// yapar").
class EyeConButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final EyeConButtonKind kind;
  final EyeConButtonSize size;
  final String? hint;

  const EyeConButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.kind = EyeConButtonKind.secondary,
    this.size = EyeConButtonSize.action,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final textStyle = size == EyeConButtonSize.critical
        ? Theme.of(context).textTheme.headlineMedium
        : Theme.of(context).textTheme.labelLarge;

    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.fromHeight(size.height)),
      textStyle: WidgetStatePropertyAll(textStyle),
      alignment: Alignment.centerLeft,
    );

    // The label wraps instead of being cut off at large text sizes.
    final child = Row(
      children: [
        ExcludeSemantics(child: Icon(icon)),
        const SizedBox(width: EyeConSpace.s),
        Expanded(child: Text(label, softWrap: true)),
      ],
    );

    final button = switch (kind) {
      EyeConButtonKind.primary => FilledButton(
        onPressed: onPressed,
        style: style,
        child: child,
      ),
      EyeConButtonKind.secondary => OutlinedButton(
        onPressed: onPressed,
        style: style,
        child: child,
      ),
    };

    if (hint == null) return button;

    // Merged so the hint belongs to the button's own node.
    return MergeSemantics(
      child: Semantics(hint: hint, child: button),
    );
  }
}

/// Section or screen heading, announced as a heading so screen-reader users
/// can jump between sections.
class EyeConHeading extends StatelessWidget {
  final String text;

  /// `true` for the screen title (28 sp), `false` for a section (24 sp).
  final bool screenTitle;

  const EyeConHeading(this.text, {super.key, this.screenTitle = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;

    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.only(
          top: EyeConSpace.m,
          bottom: EyeConSpace.xs,
        ),
        child: Text(
          text,
          style: screenTitle ? theme.headlineMedium : theme.titleLarge,
        ),
      ),
    );
  }
}

enum EyeConTone { neutral, ok, warning, error }

extension on EyeConTone {
  IconData get icon => switch (this) {
    EyeConTone.neutral => Icons.info_outline,
    EyeConTone.ok => Icons.check_circle_outline,
    EyeConTone.warning => Icons.warning_amber_rounded,
    EyeConTone.error => Icons.cancel_outlined,
  };

  Color color(BuildContext context) {
    final palette = EyeConPalette.of(context);

    return switch (this) {
      EyeConTone.neutral => Theme.of(context).colorScheme.onSurface,
      EyeConTone.ok => palette.success,
      EyeConTone.warning => palette.warning,
      EyeConTone.error => palette.danger,
    };
  }
}

/// A card that shows a state: a titled status line and detail lines, read by
/// the screen reader as ONE stop ("Gözlük bağlı. Pil yüzde 72. …").
///
/// Not a live region: when the state changes, the app's own speech says so
/// (single-channel rule), so the screen reader does not repeat it.
class EyeConStatusCard extends StatelessWidget {
  final String title;
  final List<String> lines;
  final EyeConTone tone;

  /// Spoken instead of the visible lines when they contain symbols or
  /// abbreviations ("%72" is read as "yüzde 72").
  final String? semanticsLabel;

  const EyeConStatusCard({
    super.key,
    required this.title,
    this.lines = const [],
    this.tone = EyeConTone.neutral,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final color = tone.color(context);

    return Semantics(
      container: true,
      label: semanticsLabel ?? [title, ...lines].join('. '),
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(EyeConSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(tone.icon, color: color, size: EyeConIconSize.button),
                  const SizedBox(width: EyeConSpace.xs),
                  Expanded(
                    child: Text(
                      title,
                      style: text.titleLarge?.copyWith(
                        color: tone == EyeConTone.neutral ? null : color,
                      ),
                    ),
                  ),
                ],
              ),
              for (final line in lines) ...[
                const SizedBox(height: EyeConSpace.xxs),
                Text(line, style: text.bodyLarge),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A warning strip with an icon, a sentence and an optional action button
/// ("⚠ Acil kişi kayıtlı değil  [Ekle ›]"). The sentence and the button are
/// one stop for the screen reader; the button stays a real button.
class EyeConBanner extends StatelessWidget {
  final String message;
  final EyeConTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EyeConBanner({
    super.key,
    required this.message,
    this.tone = EyeConTone.warning,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = tone.color(context);
    final prefix = switch (tone) {
      EyeConTone.error => tr('Hata', 'Error'),
      EyeConTone.warning => tr('Uyarı', 'Warning'),
      _ => tr('Bilgi', 'Info'),
    };

    final content = Row(
      children: [
        ExcludeSemantics(
          child: Icon(tone.icon, color: color, size: EyeConIconSize.button),
        ),
        const SizedBox(width: EyeConSpace.xs),
        Expanded(
          child: Text(
            message,
            semanticsLabel: '$prefix. $message',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      ],
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: EyeConSpace.xs),
      padding: const EdgeInsets.all(EyeConSpace.s),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(EyeConShapes.card),
        border: Border.all(color: color, width: EyeConStroke.border),
      ),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            content,
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: EyeConSpace.s),
              OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A settings-menu row that opens a sub-page: icon, title, current value and
/// a chevron. One stop: "Ses ve titreşim. Hız 1 kat, titreşim açık. Düğme."
class EyeConNavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback onTap;

  const EyeConNavRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.value,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: EyeConSpace.xs),
      // Merged into ONE node that keeps the button's own flags (enabled,
      // focusable for switch and keyboard access) with the combined label.
      child: MergeSemantics(
        child: Semantics(
          label: [title, ?value].join('. '),
          child: OutlinedButton(
            onPressed: onTap,
            style: const ButtonStyle(
              alignment: Alignment.centerLeft,
              padding: WidgetStatePropertyAll(EdgeInsets.all(EyeConSpace.s)),
            ),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Icon(icon, size: EyeConIconSize.button),
                  const SizedBox(width: EyeConSpace.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: text.titleMedium),
                        if (value != null)
                          Text(
                            value!,
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: EyeConIconSize.button),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One option of an [EyeConChoiceGroup].
class EyeConChoice<T> {
  final T value;
  final String label;

  /// Read after the label as part of the option ("Ev, kamera kapalı").
  final String? description;

  const EyeConChoice({
    required this.value,
    required this.label,
    this.description,
  });
}

/// A vertical list of mutually exclusive options. Each option is a 56 dp
/// row, announced as "label, description, seçili" (radio semantics), and
/// can be picked with a double tap.
class EyeConChoiceGroup<T> extends StatelessWidget {
  final List<EyeConChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onChanged;

  const EyeConChoiceGroup({
    super.key,
    required this.choices,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final palette = EyeConPalette.of(context);

    return RadioGroup<T>(
      groupValue: selected,
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
      child: Column(
        children: [
          for (final choice in choices)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: EyeConSpace.xs),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(EyeConShapes.control),
                  border: Border.all(
                    // The selected row gets a thicker, coloured outline as
                    // well as the filled radio dot.
                    color: choice.value == selected
                        ? palette.focus
                        : scheme.outline,
                    width: choice.value == selected
                        ? EyeConStroke.focus
                        : EyeConStroke.border,
                  ),
                ),
                child: RadioListTile<T>(
                  value: choice.value,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(EyeConShapes.control),
                  ),
                  title: Text(choice.label, style: text.titleMedium),
                  subtitle: choice.description == null
                      ? null
                      : Text(
                          choice.description!,
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Koyu" / "Açık" picker, used in onboarding and in Settings.
class AppearancePicker extends StatelessWidget {
  final AppAppearance selected;
  final ValueChanged<AppAppearance> onChanged;

  const AppearancePicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return EyeConChoiceGroup<AppAppearance>(
      selected: selected,
      onChanged: onChanged,
      choices: [
        EyeConChoice(
          value: AppAppearance.dark,
          label: tr('Koyu', 'Dark'),
          description: tr(
            'Siyah zemin, açık yazı. Daha az parlar.',
            'Black background, light text. Less glare.',
          ),
        ),
        EyeConChoice(
          value: AppAppearance.light,
          label: tr('Açık', 'Light'),
          description: tr(
            'Beyaz zemin, koyu yazı.',
            'White background, dark text.',
          ),
        ),
      ],
    );
  }
}
