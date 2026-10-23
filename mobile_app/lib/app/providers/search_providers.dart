import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/search_target.dart';

/// "Eşya bul" modunda aranan nesne; null = arama modu kapalı.
/// `ObstacleReporter` bu değeri her raporda okur. Değeri değiştirmek (ve
/// kullanıcıya sesli bildirmek) için `searchModeControllerProvider` kullanılır.
final searchTargetProvider = StateProvider<SearchTarget?>((ref) => null);
