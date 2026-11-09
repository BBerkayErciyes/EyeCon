import '../entities/product_info.dart';
import 'allergen_labels.dart';

const String kProductDataDisclaimer =
    'Veri topluluk kaynaklıdır, etiketi kontrol edin.';

/// The text spoken for one lookup outcome. Pure function.
///
/// Safety rules (checked by a test over every output):
/// - an empty allergen field is "Alerjen bilgisi bulunamadı", never
///   "alerjen içermiyor";
/// - nothing here ever says a product is "safe";
/// - the profile sentence "görünmüyor, ancak bu bir garanti değildir" is only
///   used when the product HAS allergen data.
String productSpeech(
  ProductInfoResult result, {
  List<String> allergenProfile = const [],
}) {
  switch (result) {
    case ProductNotFound():
      return 'Ürün veritabanında yok.';
    case ProductNetworkUnavailable():
      return 'İnternet yok, ürün bilgisi alınamadı.';
    case ProductLookupFailure(:final reason):
      return switch (reason) {
        ProductLookupFailureReason.rateLimited =>
          'Çok sık sorgulandı, biraz sonra tekrar deneyin.',
        ProductLookupFailureReason.serviceUnavailable =>
          'Ürün veritabanı şu an yanıt vermiyor.',
        ProductLookupFailureReason.timeout =>
          'Ürün bilgisi zamanında alınamadı.',
        ProductLookupFailureReason.badResponse =>
          'Ürün bilgisi okunamadı.',
      };
    case ProductFound():
      return _found(result, normalizeAllergenTags(allergenProfile));
  }
}

String _found(ProductFound product, List<String> profile) {
  final name = (product.name?.trim().isNotEmpty ?? false)
      ? product.name!.trim()
      : 'Ürün adı bilinmiyor';
  final parts = <String>[];

  final allergenHits = [
    for (final tag in profile)
      if (product.allergenTags.contains(tag)) tag,
  ];
  final traceHits = [
    for (final tag in profile)
      if (product.traceTags.contains(tag) && !allergenHits.contains(tag)) tag,
  ];

  if (allergenHits.isNotEmpty) {
    parts.add('Dikkat: ${allergenHits.map(allergenLabelTr).join(', ')} var.');
  }

  if (traceHits.isNotEmpty) {
    parts.add(
      'Dikkat: ${traceHits.map(allergenLabelTr).join(', ')} izi olabilir.',
    );
  }

  parts.add('$name.');

  if (product.hasAllergenInfo) {
    parts
      ..add(
        'Alerjen: ${product.allergenTags.map(allergenLabelTr).join(', ')}.',
      )
      ..add(kProductDataDisclaimer);

    if (profile.isNotEmpty && allergenHits.isEmpty && traceHits.isEmpty) {
      parts.add(
        'Seçtiğiniz alerjenler görünmüyor, ancak bu bir garanti değildir.',
      );
    }
  } else {
    parts.add('Alerjen bilgisi bulunamadı. Etiketi kontrol edin.');
  }

  return parts.join(' ');
}
