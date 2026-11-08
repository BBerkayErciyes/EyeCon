import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/app/bootstrap.dart';
import 'package:mobile_app/domain/services/detection_policy.dart';

void main() {
  test('eşik dosyası yüklenir', () async {
    final policy = await loadDetectionPolicy(
      loader: (_) async => '{"smoothingWindow": 5, "smoothingRequired": 3}',
    );

    expect(policy.smoothingWindow, 5);
    expect(policy.smoothingRequired, 3);
  });

  test(
    'dosya okunamazsa ya da bozuksa derlenmiş varsayılan kullanılır',
    () async {
      final missing = await loadDetectionPolicy(
        loader: (_) async => throw Exception('yok'),
      );
      final broken = await loadDetectionPolicy(loader: (_) async => '{bozuk');

      expect(missing, same(DetectionPolicy.defaults));
      expect(broken, same(DetectionPolicy.defaults));
    },
  );
}
