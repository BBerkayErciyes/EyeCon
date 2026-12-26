import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/resilience/failure_reporter.dart';
import '../../domain/ports/device_ports.dart';
import 'device_providers.dart';
import '../../application/resilience/global_error_handler.dart';
import '../../domain/entities/failure.dart';
import '../../domain/entities/persistence.dart';
import '../app_environment.dart';
import 'diagnostics_providers.dart';
import 'mode_providers.dart';
import 'persistence_providers.dart';
import 'speech_providers.dart';

/// True when the database could not be opened and in-memory stores are used.
/// Overridden in `main` from the bootstrap result.
final Provider<bool> persistenceDegradedProvider = Provider<bool>(
  (ref) => false,
);

final Provider<FailureReporter>
failureReporterProvider = Provider<FailureReporter>((ref) {
  final reporter = FailureReporter(
    clock: ref.watch(diagnosticsClockProvider),
    // Glasses-only sentences ("warnings continue") are spoken only with real glasses
    // connected and not in Home, where they give no warning.
    glassesConnected: () =>
        ref.read(glassesEnvironmentProvider) &&
        ref.read(deviceConnectionProvider).state ==
            DeviceConnectionState.connected &&
        !glassesWarningOff(
          ref.read(appEnvironmentProvider),
          ref.read(modePortProvider).state,
        ),
    announce: (a) => ref.read(announcementQueueProvider).enqueue(a),
    record: (component, kind) {
      // Coarse labels only: never the error object or its text.
      final payload = {'component': component.name, 'kind': kind.name};

      ref
          .read(eventLoggerProvider)
          .log(
            EventType.error,
            severity: EventSeverity.warning,
            payload: payload,
          );
      ref
          .read(diagnosticsLogProvider)
          .add('hata', '${component.name}: ${kind.name}');
    },
  );

  ref.onDispose(reporter.dispose);

  return reporter;
});

final Provider<GlobalErrorHandler> globalErrorHandlerProvider =
    Provider<GlobalErrorHandler>(
      (ref) => GlobalErrorHandler(
        ref.watch(failureReporterProvider),
        clock: ref.watch(diagnosticsClockProvider),
      ),
    );

/// Components currently unusable, for the status card.
final StreamProvider<Set<FailureComponent>> unavailableComponentsProvider =
    StreamProvider<Set<FailureComponent>>(
      (ref) => ref.watch(failureReporterProvider).changes,
    );
