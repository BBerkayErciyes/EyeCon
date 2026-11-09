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
  final bool Function() _configured;

  /// [configured]: false while the User-Agent contact is still the placeholder
  /// (`EYECON_CONTACT` not set); the feature is then unusable and the port is
  /// never called.
  ProductLookupController({
    required ProductInfoPort port,
    required UserSettings Function() settings,
    bool Function()? configured,
  }) : _port = port,
       _settings = settings,
       _configured = configured ?? (() => true);

  /// On, configured and the user switched it on.
  bool get isActive => _configured() && _settings().productLookupEnabled;

  Future<String?> speechFor(String barcode) async {
    final settings = _settings();

    if (!isActive) return null;

    final result = await _port.lookup(barcode);

    return productSpeech(result, allergenProfile: settings.allergenProfile);
  }
}
