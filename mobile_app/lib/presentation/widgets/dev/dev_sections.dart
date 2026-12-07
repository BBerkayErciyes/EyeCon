import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/dev_providers.dart';
import '../../../app/providers/device_providers.dart';
import '../../../app/providers/device_ui_providers.dart';
import '../../../app/providers/diagnostics_providers.dart';
import '../../../app/providers/mode_providers.dart';
import '../../../application/settings/user_settings_controller.dart';
import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_state.dart';
import '../../../application/dev/button_log.dart';
import '../../../app/providers/ui_mode_provider.dart';
import '../../../application/dev/session_csv.dart';
import '../../../domain/entities/device_events.dart';
import '../../../domain/entities/haptic_command.dart';
import '../../../domain/entities/operating_mode.dart';
import '../../../domain/ports/device_ports.dart';
import '../sos_status_card.dart';

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

String _clock(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');

  return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}

/// One collapsible block; collapsed blocks build nothing (no rebuild cost).
class DevSection extends StatelessWidget {
  final String title;
  final Widget Function() builder;
  final bool initiallyExpanded;

  const DevSection({
    super.key,
    required this.title,
    required this.builder,
    this.initiallyExpanded = false,
  });

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      title: Text(title),
      initiallyExpanded: initiallyExpanded,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [builder()],
    ),
  );
}

/// Controls: connect / disconnect / reconnect, MODE_SET, STREAM_CONTROL, CAPTURE_REQUEST,
/// HAPTIC test, SOS (dry run only).
class DevControls extends ConsumerStatefulWidget {
  const DevControls({super.key});

  @override
  ConsumerState<DevControls> createState() => _DevControlsState();
}

class _DevControlsState extends ConsumerState<DevControls> {
  bool _streamPaused = false;
  int _fpsMax = 10;
  double _quality = 30;
  HapticSide _side = HapticSide.both;
  double _duty = 60;
  double _durationMs = 500;

  @override
  Widget build(BuildContext context) {
    final phase = ref.watch(assistantControllerProvider.select((s) => s.phase));
    final retry = ref.watch(deviceRetryProvider);
    final mode = ref.watch(modePortProvider).state.userMode;
    final theme = Theme.of(context);
    final canStart =
        phase == AssistantPhase.idle ||
        phase == AssistantPhase.stopped ||
        phase == AssistantPhase.failed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: canStart
                  ? () => ref.read(assistantControllerProvider.notifier).start()
                  : null,
              child: const Text('Bağlan (asistanı başlat)'),
            ),
            OutlinedButton(
              onPressed: phase == AssistantPhase.running
                  ? () => ref.read(assistantControllerProvider.notifier).stop()
                  : null,
              child: const Text('Bağlantıyı kes (durdur)'),
            ),
            OutlinedButton(
              onPressed: retry,
              child: const Text('Yeniden bağlan'),
            ),
          ],
        ),
        const Divider(height: 24),
        Text('Mod (MODE_SET)', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SegmentedButton<OperatingMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: OperatingMode.home, label: Text('Home')),
            ButtonSegment(value: OperatingMode.saver, label: Text('Saver')),
            ButtonSegment(value: OperatingMode.full, label: Text('Full')),
          ],
          selected: {mode},
          onSelectionChanged: (next) async {
            final accepted = await ref
                .read(userSettingsControllerProvider.notifier)
                .selectMode(next.first);

            if (!context.mounted) return;
            _snack(
              context,
              accepted ? 'MODE_SET gönderildi.' : 'Mod kabul edilmedi.',
            );
            setState(() {});
          },
        ),
        const Divider(height: 24),
        Text('Akış (STREAM_CONTROL)', style: theme.textTheme.titleSmall),
        Text(
          'Yalnız Full modda etkilidir. Uygulama bunu kendiliğinden kullanmaz (karar D10); '
          'burada elle gönderilir.',
          style: theme.textTheme.bodySmall,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Akış açık'),
          value: !_streamPaused,
          onChanged: (on) => setState(() => _streamPaused = !on),
        ),
        Row(
          children: [
            const Text('fps sınırı:'),
            const SizedBox(width: 8),
            DropdownButton<int>(
              value: _fpsMax,
              items: [
                for (final v in const [3, 5, 10, 15])
                  DropdownMenuItem(value: v, child: Text('$v')),
              ],
              onChanged: (v) => setState(() => _fpsMax = v ?? _fpsMax),
            ),
          ],
        ),
        Text('JPEG kalitesi: ${_quality.round()} (0–63, geliştirici seçimi)'),
        Slider(
          value: _quality,
          min: 0,
          max: 63,
          divisions: 63,
          label: '${_quality.round()}',
          onChanged: (v) => setState(() => _quality = v),
        ),
        FilledButton.tonal(
          onPressed: () {
            final sent = ref
                .read(streamControlPortProvider)
                .setStream(
                  paused: _streamPaused,
                  fpsMax: _fpsMax,
                  jpegQuality: _quality.round(),
                );

            _snack(
              context,
              sent
                  ? 'STREAM_CONTROL gönderildi.'
                  : 'Gönderilmedi: bu kaynakta STREAM_CONTROL yok ya da bağlı değil.',
            );
          },
          child: const Text('STREAM_CONTROL gönder'),
        ),
        const Divider(height: 24),
        FilledButton.tonal(
          onPressed: () async {
            try {
              final id = await ref
                  .read(frameSourceProvider)
                  .requestCapture(CaptureResolution.vga);

              if (!context.mounted) return;
              _snack(
                context,
                id == null ? 'Çekim istendi.' : 'Çekim istendi (#$id).',
              );
            } on StateError catch (_) {
              if (!context.mounted) return;
              _snack(context, 'Cihaz bağlı değil.');
            }
          },
          child: const Text('Tek kare çek (CAPTURE_REQUEST)'),
        ),
        const Divider(height: 24),
        Text('Titreşim testi (HAPTIC)', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SegmentedButton<HapticSide>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: HapticSide.left, label: Text('Sol')),
            ButtonSegment(value: HapticSide.right, label: Text('Sağ')),
            ButtonSegment(value: HapticSide.both, label: Text('İkisi')),
          ],
          selected: {_side},
          onSelectionChanged: (next) => setState(() => _side = next.first),
        ),
        Text(
          'Duty: %${_duty.round()}  (şiddet ${(_duty * 255 / 100).round()}/255, hesaplanan)',
        ),
        Slider(
          value: _duty,
          min: 10,
          max: 100,
          divisions: 9,
          label: '%${_duty.round()}',
          onChanged: (v) => setState(() => _duty = v),
        ),
        Text('Süre: ${_durationMs.round()} ms'),
        Slider(
          value: _durationMs,
          min: 100,
          max: 2000,
          divisions: 19,
          label: '${_durationMs.round()} ms',
          onChanged: (v) => setState(() => _durationMs = v),
        ),
        FilledButton.tonal(
          onPressed: () async {
            try {
              await ref
                  .read(hapticProvider)
                  .send(
                    HapticCommand(
                      side: _side,
                      pattern: HapticPattern.continuous,
                      intensity: (_duty * 255 / 100).round(),
                      duration: Duration(milliseconds: _durationMs.round()),
                    ),
                  );

              if (!context.mounted) return;
              _snack(context, 'HAPTIC gönderildi.');
            } on StateError catch (_) {
              if (!context.mounted) return;
              _snack(context, 'Cihaz bağlı değil.');
            }
          },
          child: const Text('Titreşim gönder'),
        ),
        const Divider(height: 24),
        const DevSosPanel(),
        const SosStatusCard(),
      ],
    );
  }
}

/// Link, protocol and glasses telemetry. Every value is a real message, or "veri yok".
class DevTelemetry extends ConsumerWidget {
  const DevTelemetry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(devSnapshotProvider).valueOrNull;

    if (s == null) return const Text('Veri bekleniyor');

    final link = s.link;
    final status = s.status;
    String v(Object? value) => value == null ? 'veri yok' : '$value';
    final thermal = switch (s.thermalLevel?.name) {
      'normal' => 'normal',
      'warming' => 'ısınıyor',
      'hot' => 'sıcak',
      'critical' => 'kritik',
      _ => 'veri yok',
    };

    final rows = <(String, String)>[
      ('Kaynak', s.isMock ? '${s.sourceLabel} (sahte veri)' : s.sourceLabel),
      ('Bağlantı', v(s.connection?.name)),
      ('Ping RTT', 'veri yok (dart:io ping süresi vermez)'),
      (
        'HELLO sürümü',
        link?.helloVersion == null
            ? 'veri yok'
            : 'v${link!.helloVersion} (en düşük v${link.helloMinCompatible})',
      ),
      ('Gözlük yazılımı', v(link?.firmware)),
      ('Son kapanış kodu', v(link?.lastCloseCode)),
      ('Yeniden bağlanma denemesi', v(link?.reconnectAttempts)),
      ('FRAME_DONE gönderilen', v(link?.frameDoneSent)),
      ('Bilinmeyen mesaj', v(link?.unknownMessages)),
      (
        'Çip sıcaklığı',
        status?.chipTempC == null
            ? 'veri yok (gözlük göndermiyor)'
            : '${status!.chipTempC} °C',
      ),
      (
        'Termal seviye',
        s.thermalLevel == null ? 'veri yok (gözlük göndermiyor)' : thermal,
      ),
      (
        'Pil',
        status?.batteryPercent == null
            ? 'veri yok'
            : '%${status!.batteryPercent}',
      ),
      (
        'Wi-Fi sinyali (RSSI)',
        status?.rssiDbm == null ? 'veri yok' : '${status!.rssiDbm} dBm',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: value),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Last 30 BUTTON_EVENT (plus SOS_EVENT) rows and counters.
class DevButtons extends ConsumerWidget {
  const DevButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(devSnapshotProvider).valueOrNull;

    if (s == null) return const Text('Veri bekleniyor');

    String kind(ButtonKind k) => switch (k) {
      ButtonKind.single => 'tek',
      ButtonKind.double => 'çift',
      ButtonKind.triple => 'üçlü',
      ButtonKind.sosHold => 'uzun basış (SOS_EVENT)',
    };
    String side(ButtonSide? b) => switch (b) {
      ButtonSide.left => 'sol',
      ButtonSide.right => 'sağ',
      null => '-',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Sayaçlar: sol ${s.buttonCountsBySide[ButtonSide.left] ?? 0}, '
          'sağ ${s.buttonCountsBySide[ButtonSide.right] ?? 0}; '
          'tek ${s.buttonCountsByKind[ButtonKind.single] ?? 0}, '
          'çift ${s.buttonCountsByKind[ButtonKind.double] ?? 0}, '
          'üçlü ${s.buttonCountsByKind[ButtonKind.triple] ?? 0}, '
          'SOS ${s.buttonCountsByKind[ButtonKind.sosHold] ?? 0}',
        ),
        const SizedBox(height: 4),
        const Text(
          'Basılı tutma süresi protokolde yok: "veri yok". "Eylem" kod eşlemesinden gelen BEKLENEN eylemdir, gözlükten gözlenmedi.',
        ),
        const SizedBox(height: 8),
        if (s.buttons.isEmpty)
          const Text('Henüz düğme olayı yok')
        else
          for (final e in s.buttons)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${_clock(e.at)}  düğme ${side(e.side)}  ${kind(e.kind)}  '
                'süre: ${e.holdSeconds == null ? 'veri yok' : '${e.holdSeconds!.toStringAsFixed(1)} sn'}  '
                'eylem: ${e.expectedAction} (beklenen)',
              ),
            ),
      ],
    );
  }
}

String _csvCell(String text) => '"${text.replaceAll('"', '""')}"';

/// Event log with redacted CSV export (no SSID, password or IP).
class DevLogViewer extends ConsumerWidget {
  const DevLogViewer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(devSnapshotProvider); // four-per-second refresh
    final entries = ref.watch(diagnosticsLogProvider).entries;
    final shown = entries.reversed.take(40).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${entries.length} kayıt (son ${shown.length} gösteriliyor)'),
        const SizedBox(height: 4),
        if (shown.isEmpty) const Text('Kayıt yok'),
        for (final e in shown)
          Text(
            '${_clock(e.at)} [${e.kind}] ${e.text}',
            style: const TextStyle(fontSize: 12),
          ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            final ssid = ref.read(pairedSsidProvider).valueOrNull;
            final redactor = CsvRedactor(secrets: [?ssid]);
            final text = StringBuffer('time,kind,text\n');

            for (final e in entries) {
              text.writeln(
                '${_clock(e.at)},${_csvCell(redactor.sanitize(e.kind))},${_csvCell(redactor.sanitize(e.text))}',
              );
            }

            await _export(context, ref, kind: 'log', content: text.toString());
          },
          child: const Text('Günlüğü dışa aktar (CSV)'),
        ),
      ],
    );
  }
}

Future<void> _export(
  BuildContext context,
  WidgetRef ref, {
  required String kind,
  required String content,
}) async {
  await Clipboard.setData(ClipboardData(text: content));

  String where;

  try {
    where = await ref
        .read(devExportPortProvider)
        .save(kind: kind, content: content);
  } on Object {
    where = 'dosya yazılamadı (yalnız panoya kopyalandı)';
  }

  if (context.mounted) {
    _snack(context, 'Panoya kopyalandı. Dosya: $where');
  }
}

/// Session recording to CSV: ToF A/B, fps, temperature and button events, four rows a second.
class DevRecording extends ConsumerWidget {
  const DevRecording({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(devSnapshotProvider); // keeps the row count fresh
    ref.watch(devRecorderRevisionProvider);

    final recorder = ref.watch(devRecorderProvider);
    final snapshot = ref.watch(devSnapshotProvider).valueOrNull;

    void bump() => ref.read(devRecorderRevisionProvider.notifier).state++;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          recorder.recording
              ? 'Kayıt sürüyor: ${recorder.rows} satır (saniyede 4)'
              : 'Kayıt kapalı. Son oturum: ${recorder.text.isEmpty ? 'yok' : '${recorder.text.trim().split('\n').length - 1} satır'}',
        ),
        const SizedBox(height: 4),
        const Text(
          'Dosyaya yalnız sayılar ve durum adları yazılır: ağ adı, parola, IP ve görüntü yazılmaz. '
          'Bu ekran kapanırsa kayıt durur.',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: recorder.recording
                  ? null
                  : () {
                      recorder.start(snapshot?.at ?? DateTime.now());
                      bump();
                    },
              child: const Text('Kaydı başlat'),
            ),
            OutlinedButton(
              onPressed: recorder.recording
                  ? () {
                      recorder.stop();
                      bump();
                    }
                  : null,
              child: const Text('Kaydı durdur'),
            ),
            OutlinedButton(
              onPressed: recorder.text.isEmpty
                  ? null
                  : () => _export(
                      context,
                      ref,
                      kind: 'session',
                      content: recorder.text,
                    ),
              child: const Text('Dışa aktar (CSV)'),
            ),
          ],
        ),
      ],
    );
  }
}

/// SOS dry-run switch plus the live SOS state (counts and the SOS_ACK that went out).
class DevSosPanel extends ConsumerWidget {
  const DevSosPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(devSnapshotProvider).valueOrNull; // 4 Hz refresh
    final offered = ref.watch(debugOrProfileBuildProvider);
    final dryRun = ref.watch(devSosDryRunProvider) && offered;
    final compileDryRun = ref.watch(sosDryRunProvider);
    final stats = ref.watch(sosControllerProvider).stats;
    final now = snapshot?.at ?? DateTime.now();

    String since(DateTime? at) => at == null
        ? 'veri yok'
        : '${(now.difference(at).inMilliseconds / 1000).toStringAsFixed(1)} sn önce';

    String outcome(SosOutcome? o) => switch (o) {
      null => 'veri yok',
      SosOutcome.callPlaced => 'arama yapıldı (0)',
      SosOutcome.awaitingUser => 'kullanıcı onayı bekleniyor (1)',
      SosOutcome.failed => 'başarısız / arama yapılmadı (2)',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('SOS kuru çalıştırma'),
          subtitle: Text(
            offered
                ? (dryRun
                      ? 'AÇIK (yalnız Geliştirici ekranı açıkken geçerli): SOS_EVENT gelince arama YAPILMAZ; gözlüğe SOS_ACK "başarısız" (2) gider. '
                            'Şartnamede kuru çalıştırma için ayrı bir kod yok; "arama yapılmadı" en yakın kod 2.'
                      : 'KAPALI: doğrulanmış acil kişi varsa GERÇEK arama yapılabilir.')
                : 'Bu derlemede kullanılamaz (release).',
          ),
          value: dryRun,
          onChanged: !offered
              ? null
              : (on) async {
                  if (!on) {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Gerçek arama açılsın mı?'),
                        content: const Text(
                          'Kapatırsan gözlükten SOS gelince doğrulanmış acil kişi aranabilir.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Vazgeç'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Kapat'),
                          ),
                        ],
                      ),
                    );

                    if (ok != true) return;
                  }

                  ref.read(devSosDryRunProvider.notifier).state = on;
                },
        ),
        if (compileDryRun)
          const Text(
            'Bu derleme ayrıca EYECON_SOS_DRY_RUN ile derlenmiş: o kip "arama yapıldı" (0) diye ACK verir.',
          ),
        const SizedBox(height: 4),
        Text('Alınan SOS_EVENT: ${stats.eventsReceived} (tekrarlar dahil)'),
        Text('Son SOS_EVENT: ${since(stats.lastEventAt)}'),
        Text('Gönderilen SOS_ACK: ${stats.acksSent}'),
        Text(
          'Son SOS_ACK: ${since(stats.lastAckAt)}, sonuç: ${outcome(stats.lastAckOutcome)}',
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}
