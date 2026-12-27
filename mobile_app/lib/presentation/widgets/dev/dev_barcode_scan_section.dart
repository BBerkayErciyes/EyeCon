import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/diagnostics_providers.dart';
import '../../../application/dev/dev_barcode_scan_controller.dart';
import '../phone_actions.dart';

/// Developer screen only: "Barkod testi (telefon kamerası)". Reads a barcode with
/// the phone's camera, looks the product up and speaks the result, also while the
/// app is built for the glasses.
class DevBarcodeScanSection extends ConsumerStatefulWidget {
  const DevBarcodeScanSection({super.key});

  @override
  ConsumerState<DevBarcodeScanSection> createState() => _State();
}

class _State extends ConsumerState<DevBarcodeScanSection>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    // Not on `inactive`: the camera permission dialog causes it.
    if (lifecycle == AppLifecycleState.paused &&
        ref.read(developerOptionsVisibleProvider)) {
      ref.read(devBarcodeScanProvider.notifier).stop();
    }
  }

  static String _statusText(DevBarcodeScanState scan) => switch (scan.status) {
    DevBarcodeScanStatus.idle =>
      'Barkodu telefonun kamerasına 15-25 cm uzaktan tutun.',
    DevBarcodeScanStatus.starting => 'Kamera açılıyor…',
    DevBarcodeScanStatus.scanning => 'Barkod aranıyor… (${scan.frames} kare)',
    DevBarcodeScanStatus.lookingUp => 'Barkod okundu, ürün aranıyor…',
    DevBarcodeScanStatus.done => 'Tamamlandı (${scan.frames} kare)',
    DevBarcodeScanStatus.notFound => 'Süre doldu (${scan.frames} kare)',
    DevBarcodeScanStatus.busy =>
      'Kamera kullanımda. Önce asistanı ya da diğer kamera testini durdurun.',
    DevBarcodeScanStatus.cameraError => scan.message ?? 'Kamera açılamadı.',
  };

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(developerOptionsVisibleProvider)) {
      return const SizedBox.shrink();
    }

    ref.listen<DevBarcodeScanState>(devBarcodeScanProvider, (previous, next) {
      final speech = next.speech;

      if (speech != null && speech != previous?.speech) {
        giveFeedback(context, ref, speech);
      }
    });

    final scan = ref.watch(devBarcodeScanProvider);
    final controller = ref.read(devBarcodeScanProvider.notifier);
    final style = Theme.of(context).textTheme.bodyLarge;
    final frame = scan.frame;
    final barcode = scan.barcode;
    final speech = scan.speech;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: Text(
              'Barkod testi (telefon kamerası)',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: scan.isActive ? controller.stop : controller.start,
          child: Text(
            scan.isActive ? 'Barkod testini durdur' : 'Barkod testini başlat',
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_statusText(scan), style: style),
        ),
        if (barcode != null)
          Text('Barkod: ${barcode.value} (${barcode.format})', style: style),
        if (speech != null) Text('Söylenen: $speech', style: style),
        if (frame != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExcludeSemantics(
              child: Image.memory(
                frame.jpegBytes,
                height: 320,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
      ],
    );
  }
}
