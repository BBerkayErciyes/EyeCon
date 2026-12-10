import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/capture/last_capture_controller.dart';
import '../application/onboarding/onboarding_controller.dart';
import '../application/settings/user_settings_controller.dart';
import '../presentation/pages/app_shell.dart';
import 'navigation/navigation_host.dart';
import '../presentation/pages/onboarding_page.dart';
import 'app_theme.dart';

/// Default app language (the user can switch it in Settings). The resolved locale is sent to the engine, and Android
/// TalkBack reads every label with it (`LocaleSpan`). Without an explicit
/// Turkish locale Flutter resolves to en_US and TalkBack reads Turkish UI text
/// with an English voice.
const Locale eyeconLocale = Locale('tr');
const List<Locale> eyeconSupportedLocales = [Locale('tr'), Locale('en')];

class EyeConApp extends ConsumerStatefulWidget {
  const EyeConApp({super.key});

  @override
  ConsumerState<EyeConApp> createState() => _EyeConAppState();
}

class _EyeConAppState extends ConsumerState<EyeConApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final themes = AppThemes.resolve(
      ref.watch(userSettingsControllerProvider.select((s) => s.appearance)),
    );

    final language = ref.watch(
      userSettingsControllerProvider.select((s) => s.language),
    );

    // Developer-mode "Son çekim": keeps the in-memory holder alive app-wide (it collects only
    // while developer mode is on) without rebuilding the app on each capture.
    ref.listen(lastCaptureProvider, (_, _) {});

    // `tr()` texts are not inherited widgets: rebuild every element once the
    // language changes. State and open screens are kept.
    ref.listen(userSettingsControllerProvider.select((s) => s.language), (
      _,
      _,
    ) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        void rebuild(Element element) {
          element.markNeedsBuild();
          element.visitChildren(rebuild);
        }

        (context as Element).visitChildren(rebuild);
      });
    });

    return MaterialApp(
      title: 'EyeCon',
      navigatorKey: _navigatorKey,
      // Status-bar icons for screens without an AppBar (Home, SOS).
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value:
            (Theme.of(context).brightness == Brightness.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(statusBarColor: Colors.transparent),
        child: NavigationHost(
          navigatorKey: _navigatorKey,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      // TalkBack reads the labels with this locale.
      locale: Locale(language.name),
      supportedLocales: eyeconSupportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      // One theme at a time, chosen by the user (dark by default). Both are
      // already high contrast, so the system high-contrast flag changes
      // nothing and the user's choice is never overridden.
      theme: themes.theme,
      darkTheme: themes.theme,
      highContrastTheme: themes.theme,
      highContrastDarkTheme: themes.theme,
      themeMode: themes.mode,
      home: const AppGate(),
    );
  }
}

/// İlk açılışta kurulum, sonrasında ana ekran. Kayıtlı ayar okunana kadar
/// kısa bir bekleme ekranı gösterilir (ana ekran bir an görünüp kuruluma
/// dönüşmesin diye).
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = ref.watch(onboardingDoneProvider);

    return done.when(
      data: (finished) => finished
          ? const AppShell()
          : OnboardingPage(
              onFinished: () => ref.invalidate(onboardingDoneProvider),
            ),
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => const AppShell(),
    );
  }
}
