import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/onboarding/onboarding_controller.dart';
import '../presentation/pages/home_page.dart';
import '../presentation/pages/onboarding_page.dart';

class EyeConApp extends StatelessWidget {
  const EyeConApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EyeCon',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.blue,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.blue,
        brightness: Brightness.dark,
      ),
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
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => const HomePage(),
    );
  }
}
