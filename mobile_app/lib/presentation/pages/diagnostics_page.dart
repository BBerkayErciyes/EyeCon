import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_environment.dart';
import '../../app/providers/device_ui_providers.dart';
import '../../app/providers/diagnostics_providers.dart';
import '../../application/assistant/assistant_controller.dart';
import '../../application/diagnostics/diagnostics.dart';
import '../../application/settings/user_settings_controller.dart';
import '../widgets/barcode_fixture_section.dart';
import '../widgets/developer_tools.dart';
import '../widgets/developer_panel.dart';
import '../widgets/dev/dev_barcode_scan_section.dart';
import '../widgets/product_lookup_test_section.dart';
import '../widgets/screen_preview.dart';
import '../../application/assistant/assistant_state.dart';

/// Developer diagnostics: read-only view of the connection, protocol, counters,
/// event log and model timings. No frame images, phone numbers or passwords.
/// The copy button puts the REDACTED text on the clipboard (no file, no share).
class DiagnosticsPage extends ConsumerStatefulWidget {
  /// How often the counters are re-read.
  final Duration refreshEvery;

  const DiagnosticsPage({
    super.key,
    this.refreshEvery = const Duration(seconds: 1),
  });

  @override
  ConsumerState<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends ConsumerState<DiagnosticsPage> {
  Timer? _timer;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.refreshEvery, (_) {
      if (!mounted) return;
      ref.invalidate(diagnosticsSnapshotProvider);
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Clears counters and statistics only; writes one line to the event log.
  void _reset() {
    ref.read(diagnosticsCollectorProvider).resetStats();
    ref.invalidate(diagnosticsSnapshotProvider);
    setState(() {});
  }

  Future<void> _copy(DiagnosticsSnapshot snapshot) async {
    final log = ref.read(diagnosticsLogProvider);

    await Clipboard.setData(
      ClipboardData(
        text: redactDiagnostics('${snapshot.export()}\n\n${log.export()}'),
      ),
    );

    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(diagnosticsSnapshotProvider);
    final log = ref.watch(diagnosticsLogProvider);
    final entries = log.entries.reversed.take(100).toList();
    final settings = ref.watch(userSettingsControllerProvider);
    final retry = ref.watch(deviceRetryProvider);
    final style = Theme.of(context).textTheme.bodyLarge;

    String v(Object? value) => value == null ? 'veri yok' : '$value';

    return Scaffold(
      appBar: AppBar(title: const Text('Geliştirici seçenekleri')),
      body: SafeArea(
        // Small, bounded page: build everything so all headers are in the
        // semantics tree (a lazy list would drop the lower sections).
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(context, 'Bağlantı'),
              if (ref.watch(
                    assistantControllerProvider.select((s) => s.errorMessage),
                  )
                  case final raw?)
                Text('Son başlatma hatası (ham): $raw', style: style),
              Text('Durum: ${snapshot.connection}', style: style),
              Text('Adres: ${v(snapshot.hostPort)}', style: style),
              Text('Gözlük ağı: ${v(snapshot.ssid)}', style: style),
              Text('Mod: ${v(snapshot.mode)}', style: style),
              Text(
                'Pil: ${v(snapshot.batteryPercent)}  Sinyal: ${v(snapshot.signal)}',
                style: style,
              ),
              Text('SOS: ${v(snapshot.sos)}', style: style),
              if (retry != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () {
                      ref
                          .read(diagnosticsLogProvider)
                          .add('eylem', 'Bağlantıyı yeniden dene');
                      retry();
                    },
                    child: const Text('Bağlantıyı yeniden dene'),
                  ),
                ),
              _header(context, 'Protokol'),
              Text('Sürüm: ${v(snapshot.protocolVersion)}', style: style),
              Text('Gözlük yazılımı: ${v(snapshot.firmware)}', style: style),
              Text(
                'Son MODE_STATE: ${v(snapshot.lastModeState)}',
                style: style,
              ),
              _header(context, 'Sayaçlar'),
              Text('Alınan kare: ${snapshot.framesReceived}', style: style),
              Text(
                'Gönderilen FRAME_DONE: ${snapshot.frameDoneSent}',
                style: style,
              ),
              Text('ToF mesajı: ${snapshot.tofReceived}', style: style),
              Text('STATUS: ${snapshot.statusReceived}', style: style),
              Text(
                'Bilinmeyen mesaj: ${snapshot.unknownMessages}',
                style: style,
              ),
              Text(
                'Son ToF: sol ${v(snapshot.lastTofLeftMm)} mm, '
                'sağ ${v(snapshot.lastTofRightMm)} mm',
                style: style,
              ),
              Text(
                'Yakalama: ${snapshot.captureOk} tamam, '
                '${snapshot.captureTimeouts} zaman aşımı, '
                'son ${v(snapshot.lastCaptureMs)} ms',
                style: style,
              ),
              Text(
                'Yakalama zaman aşımı oranı: ${snapshot.captureStats.rateText()} '
                '(${snapshot.captureStats.total} yakalama)',
                style: style,
              ),
              Text(
                'Yakalama süresi (ms): ${snapshot.captureStats.durations.summary()}',
                style: style,
              ),
              Text(
                'Yakalama 2 sn üstü (SRS hedefi): '
                '${snapshot.captureStats.overSrsTarget}',
                style: style,
              ),
              Text(
                'Yakalama 4 sn ve üstü (uygulama sınırı): '
                '${snapshot.captureStats.overAppTimeout}',
                style: style,
              ),
              Text(
                'FRAME_DONE/kare oranı: ${snapshot.frameDoneRatioText}',
                style: style,
              ),
              Text(
                'Burst başına kare: ${snapshot.burstStats.summary()}',
                style: style,
              ),
              Text(
                'Barkod tarama (ms): ${snapshot.barcodeScanStats.summary()}, '
                'bulunan ${snapshot.barcodeScansFound}',
                style: style,
              ),
              Text(
                'Taranan kare: ${snapshot.barcodeFramesScanned}, '
                'barkod bulunan kare: ${snapshot.barcodeScansFound}',
                style: style,
              ),
              Text(
                'Son yakalama çözünürlüğü: ${snapshot.lastCaptureSizeText}',
                style: style,
              ),
              Text('Son oturum: ${snapshot.lastSessionText}', style: style),
              for (final line in snapshot.lastScanFrameLines)
                Text(line, style: style),
              Text(
                'Ürün sorgusu: ${snapshot.productCountersText}',
                style: style,
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _reset,
                  child: const Text('Sayaçları sıfırla'),
                ),
              ),
              _header(context, 'Olay günlüğü'),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => _copy(snapshot),
                child: Text(_copied ? 'Kopyalandı' : 'Kopyala'),
              ),
              const SizedBox(height: 8),
              if (entries.isEmpty)
                Text('Henüz olay yok.', style: style)
              else
                for (final e in entries)
                  Text(
                    '${_clock(e.at)} [${e.kind}] ${e.text}',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
              _header(context, 'Model ve performans'),
              Text('Model profili: ${v(snapshot.modelProfile)}', style: style),
              Text(
                'Son çıkarım: ${snapshot.lastInferenceMs == null ? 'veri yok' : '${snapshot.lastInferenceMs} ms'}',
                style: style,
              ),
              Text(
                'Çıkarım süresi (ms): ${snapshot.inferenceStats.summary()}',
                style: style,
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Geliştirici modu'),
                value: settings.developerMode,
                onChanged: (on) async {
                  await ref
                      .read(userSettingsControllerProvider.notifier)
                      .setDeveloperMode(on);

                  if (!on && context.mounted) Navigator.of(context).pop();
                },
              ),
              // Device environment, debug/profile builds only (the card never exists in release).
              if (ref.watch(appEnvironmentProvider) == AppEnvironment.device &&
                  ref.watch(debugOrProfileBuildProvider))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Son kare önizlemesi'),
                  subtitle: const Text(
                    'Ana ekranda gözlükten gelen son kare. Bellekte tutulur, kaydedilmez.',
                  ),
                  value: settings.framePreviewEnabled,
                  onChanged: (on) => ref
                      .read(userSettingsControllerProvider.notifier)
                      .setFramePreviewEnabled(on),
                ),
              // Moved here from the home screen (prompt 55): scenario choice, mock
              // environment only.
              if (ref.watch(appEnvironmentProvider) == AppEnvironment.mock) ...[
                _header(context, 'Senaryo'),
                DeveloperPanel(
                  locked: !const [
                    AssistantPhase.idle,
                    AssistantPhase.stopped,
                    AssistantPhase.failed,
                  ].contains(ref.watch(assistantControllerProvider).phase),
                ),
              ],
              const BarcodeFixtureSection(),
              const ProductLookupTestSection(),
              const DevBarcodeScanSection(),
              _header(context, 'Ekran önizleme'),
              const ScreenPreviewSection(),
              // Moved here from the home screen (prompt 53): model choice and
              // benchmarks, phone/mock environments only.
              if (ref.watch(appEnvironmentProvider) !=
                  AppEnvironment.device) ...[
                _header(context, 'Model ve ölçüm araçları'),
                const DeveloperTools(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.titleLarge),
      ),
    );
  }

  static String _clock(DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');

    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }
}
