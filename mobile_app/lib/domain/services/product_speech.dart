import '../entities/product_info.dart';
import 'allergen_labels.dart';
import '../localization/app_language.dart';

String get kProductDataDisclaimer =>
    tr('Etiketi kontrol edin.', 'Check the label.');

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
      return tr('Ürün veritabanında yok.', 'Not in the product database.');
    case ProductNetworkUnavailable():
      return tr(
        'İnternet yok, ürün bilgisi alınamadı.',
        'No internet, could not get product information.',
      );
    case ProductLookupFailure(:final reason):
      return switch (reason) {
        ProductLookupFailureReason.rateLimited => tr(
          'Çok sık sorgulandı, biraz sonra tekrar deneyin.',
          'Too many lookups, try again shortly.',
        ),
        ProductLookupFailureReason.serviceUnavailable => tr(
          'Ürün veritabanı şu an yanıt vermiyor.',
          'The product database is not responding right now.',
        ),
        ProductLookupFailureReason.timeout => tr(
          'Ürün bilgisi zamanında alınamadı.',
          'Product information did not arrive in time.',
        ),
        ProductLookupFailureReason.badResponse => tr(
          'Ürün bilgisi okunamadı.',
          'Could not read product information.',
        ),
      };
    case ProductFound():
      return _found(result, normalizeAllergenTags(allergenProfile));
  }
}

String _found(ProductFound product, List<String> profile) {
  final name = (product.name?.trim().isNotEmpty ?? false)
      ? product.name!.trim()
      : tr('Ürün adı bilinmiyor', 'Product name unknown');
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
    parts.add(
      tr(
        'Dikkat: ${allergenHits.map(allergenLabelTr).join(', ')} var.',
        'Warning: contains ${allergenHits.map(allergenLabelTr).join(', ')}.',
      ),
    );
  }

  if (traceHits.isNotEmpty) {
    parts.add(
      tr(
        'Dikkat: ${traceHits.map(allergenLabelTr).join(', ')} izi içerebilir.',
        'Warning: may contain traces of ${traceHits.map(allergenLabelTr).join(', ')}.',
      ),
    );
  }

  parts.add(
    product.name?.trim().isNotEmpty ?? false
        ? tr('Ürün: $name.', 'Product: $name.')
        : '$name.',
  );

  if (product.hasAllergenInfo) {
    parts
      ..add(
        tr(
          'Alerjen: ${product.allergenTags.map(allergenLabelTr).join(', ')}.',
          'Allergens: ${product.allergenTags.map(allergenLabelTr).join(', ')}.',
        ),
      )
      ..add(kProductDataDisclaimer);

    if (profile.isNotEmpty && allergenHits.isEmpty && traceHits.isEmpty) {
      parts.add(
        tr(
          'Seçtiğiniz alerjenler görünmüyor, ancak bu bir garanti değildir.',
          'Your selected allergens do not appear, but this is not a guarantee.',
        ),
      );
    }
  } else {
    parts.add(
      tr(
        'Alerjen bilgisi bulunamadı. Etiketi kontrol edin.',
        'No allergen information found. Check the label.',
      ),
    );
  }

  return parts.join(' ');
}

/// Fixed warning shown on the product card, always.
String get kProductCardDisclaimer => tr(
  'Veri topluluk kaynaklıdır; etiketi kontrol edin.',
  'The data is community sourced; check the label.',
);

/// Lines of the product card (same safety rules as [productSpeech]); the last
/// line is always [kProductCardDisclaimer].
List<String> productCardLines(
  ProductInfoResult result, {
  List<String> allergenProfile = const [],
}) {
  if (result is! ProductFound) {
    return [
      productSpeech(result, allergenProfile: allergenProfile),
      kProductCardDisclaimer,
    ];
  }

  final profile = normalizeAllergenTags(allergenProfile);
  final lines = <String>[];
  final allergenHits = [
    for (final tag in profile)
      if (result.allergenTags.contains(tag)) tag,
  ];
  final traceHits = [
    for (final tag in profile)
      if (result.traceTags.contains(tag) && !allergenHits.contains(tag)) tag,
  ];

  if (allergenHits.isNotEmpty) {
    lines.add(
      tr(
        'Dikkat: ${allergenHits.map(allergenLabelTr).join(', ')} var.',
        'Warning: contains ${allergenHits.map(allergenLabelTr).join(', ')}.',
      ),
    );
  }

  if (traceHits.isNotEmpty) {
    lines.add(
      tr(
        'Dikkat: ${traceHits.map(allergenLabelTr).join(', ')} izi içerebilir.',
        'Warning: may contain traces of ${traceHits.map(allergenLabelTr).join(', ')}.',
      ),
    );
  }

  lines.add(
    (result.name?.trim().isNotEmpty ?? false)
        ? result.name!.trim()
        : tr('Ürün adı bilinmiyor', 'Product name unknown'),
  );

  if (result.brand != null) {
    lines.add(tr('Marka: ${result.brand}', 'Brand: ${result.brand}'));
  }

  lines.add(
    result.hasAllergenInfo
        ? tr(
            'Alerjen: ${result.allergenTags.map(allergenLabelTr).join(', ')}',
            'Allergens: ${result.allergenTags.map(allergenLabelTr).join(', ')}',
          )
        : tr('Alerjen bilgisi bulunamadı.', 'No allergen information found.'),
  );

  if (result.traceTags.isNotEmpty) {
    lines.add(
      tr(
        'İz: ${result.traceTags.map(allergenLabelTr).join(', ')}',
        'Traces: ${result.traceTags.map(allergenLabelTr).join(', ')}',
      ),
    );
  }

  lines.add(kProductCardDisclaimer);

  return lines;
}
