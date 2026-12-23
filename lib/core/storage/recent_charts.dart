import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/birth_input.dart';

/// One chart opened recently.
class RecentChart {
  final BirthInput input;
  final String baziString;

  const RecentChart({required this.input, required this.baziString});

  /// Same person, as far as the list is concerned: same pillars and gender.
  String get key => '$baziString|${input.gender.name}';

  Map<String, dynamic> toJson() =>
      {'input': input.toJson(), 'bazi': baziString};

  factory RecentChart.fromJson(Map<String, dynamic> j) => RecentChart(
        input: BirthInput.fromJson(j['input'] as Map<String, dynamic>),
        baziString: j['bazi'] as String,
      );
}

/// The last few charts, newest first, kept on this device only.
class RecentChartStore {
  static const _key = 'recent_charts_v1';
  static const int kMax = 12;

  Future<List<RecentChart>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return const [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          RecentChart.fromJson(e as Map<String, dynamic>),
      ];
    } catch (_) {
      // A convenience list: unreadable means empty, never a crash.
      return const [];
    }
  }

  Future<void> add(RecentChart chart) async => _write([
        chart,
        for (final c in await load())
          if (c.key != chart.key) c,
      ].take(kMax).toList());

  Future<void> remove(RecentChart chart) async => _write([
        for (final c in await load())
          if (c.key != chart.key) c,
      ]);

  Future<void> _write(List<RecentChart> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final c in list) c.toJson()]));
  }
}
