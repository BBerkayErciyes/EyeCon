import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/settings/connection_test_controller.dart';

/// Eşleştirmede "Bağlantıyı dene" (yalnızca `EYECON_ENV=device`). Girilen
/// SSID/parolayla bir kez katılmayı dener, sonra ağdan ayrılır. Sonuç ekranda
/// gösterilir ve ekran okuyucuya okunur (`liveRegion`).
class ConnectionTestButton extends ConsumerStatefulWidget {
  /// Basıldığı andaki alan değerleri.
  final String Function() ssid;
  final String Function() passphrase;

  const ConnectionTestButton({
    super.key,
    required this.ssid,
    required this.passphrase,
  });

  @override
  ConsumerState<ConnectionTestButton> createState() =>
      _ConnectionTestButtonState();
}

class _ConnectionTestButtonState extends ConsumerState<ConnectionTestButton> {
  @override
  void initState() {
    super.initState();

    // Başka ekranda kalan eski sonuç gösterilmesin.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(connectionTestControllerProvider.notifier).reset();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(appEnvironmentProvider) != AppEnvironment.device) {
      return const SizedBox.shrink();
    }

    final test = ref.watch(connectionTestControllerProvider);
    final running = ConnectionTestController.isAssistantActive(
      ref.watch(assistantControllerProvider.select((s) => s.phase)),
    );

    final String label;
    final String semantics;

    if (running) {
      label = 'Önce durdurun';
      semantics =
          'Bağlantıyı dene kullanılamıyor. Asistan çalışıyor; önce '
          'ana ekranda Durdur düğmesine basın.';
    } else if (test.testing) {
      label = 'Deneniyor…';
      semantics = 'Gözlük ağına bağlanma deneniyor.';
    } else {
      label = 'Bağlantıyı dene';
      semantics =
          'Bağlantıyı dene. Girilen ağ adı ve parolayla gözlüğün '
          'ağına bir kez bağlanmayı dener. Telefon bir onay penceresi '
          'gösterebilir.';
    }

    final enabled = !running && !test.testing;
    final message = test.message;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          enabled: enabled,
          label: semantics,
          excludeSemantics: true,
          onTap: enabled ? _run : null,
          child: OutlinedButton.icon(
            onPressed: enabled ? _run : null,
            icon: Icon(test.testing ? Icons.hourglass_top : Icons.wifi_find),
            label: Text(label),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(64),
            ),
          ),
        ),
        if (!running)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ExcludeSemantics(
              child: Text(
                'Telefon bir onay penceresi gösterebilir.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              // Ayrı düğüm: düğmeyle birleşmeden, değişince okunur.
              container: true,
              liveRegion: true,
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: test.status == ConnectionTestStatus.failed
                      ? Theme.of(context).colorScheme.error
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _run() {
    ref
        .read(connectionTestControllerProvider.notifier)
        .test(ssid: widget.ssid(), passphrase: widget.passphrase());
  }
}
