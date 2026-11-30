import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/providers/resilience_providers.dart';
import 'app/providers/vision_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _registerFontLicenses();

  // Dikey kilit: telefon elde ya da cepte kullanılır. Kamera karelerinin yönü
  // `PhoneCameraAdapter` içinde dik hale getirilir (bkz. jpeg_normalizer.dart).
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  final persistence = await bootstrapPersistence();
  final container = ProviderContainer(
    overrides: [
      ...persistence.overrides,
      persistenceDegradedProvider.overrideWithValue(persistence.degraded),
      detectionPolicyProvider.overrideWithValue(await loadDetectionPolicy()),
    ],
  );

  // One entry point for uncaught errors: generic announcement, rate-limited.
  container.read(globalErrorHandlerProvider).install();

  runApp(
    UncontrolledProviderScope(container: container, child: const EyeConApp()),
  );
}

void _registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final family in ['Inter', 'PlayfairDisplay']) {
      yield LicenseEntryWithLineBreaks([
        family,
      ], await rootBundle.loadString('assets/fonts/OFL-$family.txt'));
    }
  });
}
