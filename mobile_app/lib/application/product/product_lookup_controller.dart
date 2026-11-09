import '../../domain/entities/persistence.dart';
import '../../domain/ports/product_info_port.dart';
import '../../domain/services/product_speech.dart';

/// Turns a scanned barcode into the text to speak. No UI uses it yet.
///
/// Returns null when the user has not switched "Ürün bilgisi sorgusu" on: the
/// barcode number then never leaves the phone.
class ProductLookupController {
  final ProductInfoPort _port;
  final UserSettings Function() _settings;

  ProductLookupController({
    required ProductInfoPort port,
    required UserSettings Function() settings,
  }) : _port = port,
       _settings = settings;

  Future<String?> speechFor(String barcode) async {
    final settings = _settings();

    if (!settings.productLookupEnabled) return null;

    final result = await _port.lookup(barcode);

    return productSpeech(result, allergenProfile: settings.allergenProfile);
  }
}
