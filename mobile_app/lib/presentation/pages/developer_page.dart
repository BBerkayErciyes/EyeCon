import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/device_status_card.dart';
import '../widgets/dev/dataset_record_panel.dart';
import '../widgets/dev/dev_camera_panel.dart';
import '../widgets/dev/dev_mode_switch.dart';
import '../widgets/dev/dev_sections.dart';
import '../widgets/dev/dev_tof_panel.dart';
import '../widgets/dev/last_capture_card.dart';
import 'settings_page.dart';

/// Developer face of the app. Observation first; the only things it can send are the manual
/// controls in "Kontroller". Settings stay reachable from the app bar.
class DeveloperPage extends ConsumerWidget {
  const DeveloperPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('EyeCon Geliştirici'),
        actions: [
          const DevModeSwitch(),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Ayarlar',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            const DeviceStatusCard(developerView: true),
            const SizedBox(height: 8),
            const DatasetRecordPanel(),
            const DevCameraPanel(),
            const LastCaptureCard(),
            const DevTofPanel(),
            DevSection(title: 'Kontroller', builder: () => const DevControls()),
            DevSection(title: 'Telemetri', builder: () => const DevTelemetry()),
            DevSection(
              title: 'Düğme olayları (son 30)',
              builder: () => const DevButtons(),
            ),
            DevSection(
              title: 'Olay günlüğü',
              builder: () => const DevLogViewer(),
            ),
            DevSection(
              title: 'Oturum kaydı (CSV)',
              builder: () => const DevRecording(),
            ),
          ],
        ),
      ),
    );
  }
}
