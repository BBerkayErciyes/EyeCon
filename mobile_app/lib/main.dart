import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Tespit kutuları kamera karesinin ham (yatay) yönüne göre hesaplanır.
  // Yatay kilit, önizleme ile karenin aynı yönde olmasını ve sol/sağ ayrımının
  // doğru çıkmasını garanti eder.
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  runApp(
    ProviderScope(
      overrides: await persistenceOverrides(),
      child: const EyeConApp(),
    ),
  );
}
