import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/recent_charts.dart';

final recentChartStoreProvider =
    Provider<RecentChartStore>((ref) => RecentChartStore());

/// Recently opened charts. Invalidate after changing the store.
final recentChartsProvider = FutureProvider<List<RecentChart>>(
    (ref) => ref.watch(recentChartStoreProvider).load());
