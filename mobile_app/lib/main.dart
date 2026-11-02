import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Dikey kilit: telefon elde ya da cepte kullanılır. Kamera karelerinin yönü
  // `PhoneCameraAdapter` içinde dik hale getirilir (bkz. jpeg_normalizer.dart).
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  runApp(
    ProviderScope(
      overrides: await persistenceOverrides(),
      child: const EyeConApp(),
    ),
  );
}
