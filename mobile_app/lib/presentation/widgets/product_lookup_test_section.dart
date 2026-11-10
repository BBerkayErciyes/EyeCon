import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/diagnostics_providers.dart';
import '../../app/providers/product_providers.dart';
import '../../application/diagnostics/product_lookup_self_test.dart';
import '../../data/device/network_status.dart';

/// Developer screen only: "Ağ durumu" and "Ürün sorgusu testi". The test sends
/// one fixed, public barcode through the production lookup path and shows the raw
/// answer; it is the only place allergen tags are shown raw.
class ProductLookupTestSection extends ConsumerStatefulWidget {
  const ProductLookupTestSection({super.key});

  @override
  ConsumerState<ProductLookupTestSection> createState() => _State();
}

class _State extends ConsumerState<ProductLookupTestSection> {
  NetworkStatusInfo? _network;
  ProductSelfTestReport? _report;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _refreshNetwork();
  }

  Future<void> _refreshNetwork() async {
    final info = await ref.read(networkStatusSourceProvider).read();

    if (mounted) setState(() => _network = info);
  }

  Future<void> _run() async {
    setState(() => _running = true);

    final report = await ref.read(productLookupSelfTestProvider).run();

    if (!mounted) return;

    setState(() {
      _running = false;
      _report = report;
    });
    _refreshNetwork();
  }

  static String _clock(DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');

    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(developerOptionsVisibleProvider)) {
      return const SizedBox.shrink();
    }

    final style = Theme.of(context).textTheme.bodyLarge;
    final network = _network;
    final report = _report;
    final configured = ref.watch(productLookupConfiguredProvider);

    Widget header(String text) => Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleLarge),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header('Ağ durumu'),
        if (network == null)
          Text('Okunuyor…', style: style)
        else ...[
          Text('Varsayılan ağ: ${network.defaultType}', style: style),
          Text(
            'Mobil veri mevcut: ${network.mobileAvailable ? 'evet' : 'hayır'}',
            style: style,
          ),
          Text(
            'Süreç gözlük ağına bağlı: '
            '${network.processBoundToWifi ? 'evet' : 'hayır'}',
            style: style,
          ),
          Text(
            'Son ağ değişimi: '
            '${network.lastChange == null ? 'veri yok' : _clock(network.lastChange!)}',
            style: style,
          ),
        ],
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _refreshNetwork,
          child: const Text('Ağ durumunu yenile'),
        ),
        header('Ürün sorgusu testi'),
        if (!configured)
          Text('İletişim adresi yapılandırılmadı.', style: style)
        else
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _running ? null : _run,
            child: Text(
              _running ? 'Sorgulanıyor…' : 'Ürün sorgusu testini başlat',
            ),
          ),
        if (report != null) ...[
          Text(
            'Sonuç: ${productSelfTestClassText(report.result)}',
            style: style,
          ),
          Text('Süre: ${report.ms} ms', style: style),
          Text('HTTP durumu: ${report.statusCode ?? 'veri yok'}', style: style),
          Text('Kullanılan ağ: ${report.network}', style: style),
          if (report.productName != null)
            Text('Ürün adı: ${report.productName}', style: style),
          if (report.result == ProductSelfTestClass.found) ...[
            Text('allergens_tags: ${report.allergenTags}', style: style),
            Text('traces_tags: ${report.traceTags}', style: style),
          ],
        ],
      ],
    );
  }
}
