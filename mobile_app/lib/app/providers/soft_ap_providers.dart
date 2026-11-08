import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/device/android_soft_ap_connector.dart';
import '../../data/mocks/fake_soft_ap_connector.dart';
import '../../domain/ports/soft_ap_connector.dart';
import '../app_environment.dart';

/// S1 spike: nothing reads this provider yet (docs/softap_spike.md). Device mode on Android
/// gets the real connector; every other case (phone, mock, iOS, desktop, tests) a fake.
final Provider<SoftApConnector> softApConnectorProvider =
    Provider<SoftApConnector>((ref) {
      final real =
          ref.watch(appEnvironmentProvider) == AppEnvironment.device &&
          Platform.isAndroid;

      return real ? AndroidSoftApConnector() : FakeSoftApConnector();
    });
