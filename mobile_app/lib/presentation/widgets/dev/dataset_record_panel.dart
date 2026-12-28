import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_environment.dart';
import '../../../app/providers/diagnostics_providers.dart';
import '../../../application/dev/dataset_recorder.dart';
import '../../../application/status/device_status_controller.dart';

/// "Veri seti kaydı (Record dataset)": developer screen, glasses build only. Shows the saved
/// image count and the die temperature; recording goes on when this screen is left or locked.
class DatasetRecordPanel extends ConsumerWidget {
  const DatasetRecordPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(appEnvironmentProvider) != AppEnvironment.device ||
        !ref.watch(developerOptionsVisibleProvider)) {
      return const SizedBox.shrink();
    }

    final recorder = ref.watch(datasetRecorderProvider);
    final die = ref.watch(
      deviceStatusControllerProvider.select((s) => s.chipTempC),
    );
    final controller = ref.read(datasetRecorderProvider.notifier);
    final theme = Theme.of(context);
    final stop = recorder.stop;
    final folder = recorder.folder;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Veri seti kaydı (Record dataset)'),
              subtitle: const Text(
                'Yarım saniyede bir gözlük karesini bu telefona kaydeder. '
                'Tam moda geçer, bitince önceki moda döner. Ekran kilitliyken sürer. '
                'Hiçbir yere yüklenmez.',
              ),
              value: recorder.recording,
              onChanged: recorder.busy
                  ? null
                  : (on) => on ? controller.start() : controller.stop(),
            ),
            Text(
              'Kaydedilen kare: ${recorder.saved}',
              style: theme.textTheme.titleMedium,
            ),
            Text(
              'Çip sıcaklığı: ${die == null ? 'bilinmiyor' : '$die °C'} '
              '($kDatasetMaxDieC °C\'de kayıt durur)',
            ),
            if (stop != null) Text(describeDatasetStop(stop)),
            if (folder != null)
              Text('Klasör: $folder', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: recorder.recording ? controller.stop : null,
              icon: const Icon(Icons.stop),
              label: const Text('Veri kaydını durdur'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Why recording ended or did not start. Pure; tested.
String describeDatasetStop(DatasetStop stop) => switch (stop) {
  DatasetStop.user => 'Kayıt durduruldu.',
  DatasetStop.hot =>
    'Gözlük sıcak ($kDatasetMaxDieC °C ve üstü): kayıt durdu. Soğumasını bekleyin.',
  DatasetStop.storageLow =>
    'Telefonda ${kDatasetMinFreeBytes ~/ (1024 * 1024)} MB\'tan az boş yer var: kayıt durdu.',
  DatasetStop.storageError => 'Depolamaya yazılamadı ya da boş yer okunamadı.',
  DatasetStop.modeChanged =>
    'Tam moddan çıkıldı (mod değişti ya da pil düşük): kayıt durdu.',
  DatasetStop.assistantStopped => 'Asistan durduruldu: kayıt da durdu.',
  DatasetStop.notConnected =>
    'Başlamadı: önce asistanı başlatın ve gözlüğün bağlanmasını bekleyin.',
  DatasetStop.dieUnknown =>
    'Başlamadı: gözlük sıcaklık bildirmiyor, ısınma koruması çalışamaz.',
  DatasetStop.modeRefused =>
    'Başlamadı: gözlük Tam moda geçmedi (pil düşük olabilir).',
};
