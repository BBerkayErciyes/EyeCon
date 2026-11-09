import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/onboarding/onboarding_controller.dart';
import '../application/settings/user_settings_controller.dart';
import '../presentation/pages/home_page.dart';
import 'navigation/navigation_host.dart';
import '../presentation/pages/onboarding_page.dart';
import 'app_theme.dart';

/// App language. The resolved locale is sent to the engine, and Android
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
      ref.watch(userSettingsControllerProvider.select((s) => s.highContrast)),
    );

    return MaterialApp(
      title: 'EyeCon',
      navigatorKey: _navigatorKey,
      builder: (context, child) => NavigationHost(
        navigatorKey: _navigatorKey,
        child: child ?? const SizedBox.shrink(),
      ),
      locale: eyeconLocale,
      supportedLocales: eyeconSupportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: themes.light,
      darkTheme: themes.dark,
      highContrastTheme: themes.highContrastLight,
      highContrastDarkTheme: themes.highContrastDark,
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
          ? const HomePage()
          : OnboardingPage(
              onFinished: () => ref.invalidate(onboardingDoneProvider),
            ),
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => const HomePage(),
    );
  }
}
