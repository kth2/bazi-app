import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'case_record.dart';
import 'cases_db.dart';

import 'case_backup_io.dart'
    if (dart.library.js_interop) 'case_backup_web.dart' as impl;

/// What a restore did, for the message shown afterwards.
class RestoreResult {
  final int added;
  final int updated;
  final int unchanged;

  /// The 条例 set in the file, when it carried one.
  final Map<String, dynamic>? customRules;

  const RestoreResult({
    this.added = 0,
    this.updated = 0,
    this.unchanged = 0,
    this.customRules,
  });
}

/// Getting the journal back, and keeping it from being lost.
///
/// The journal lives in one browser's storage. Export existed but nothing
/// read the file back, so a new phone or a cleared browser meant starting
/// over — with months of hand-entered outcomes gone.
class CaseBackup {
  CaseBackup._();

  /// Lets the user choose a file; null when they cancel.
  static Future<String?> pickFile() => impl.pickJsonFile();

  /// Asks the browser not to evict this site's storage under disk pressure.
  static Future<void> requestPersistence() => impl.requestPersistentStorage();

  /// Merges an exported journal into [store]. Never deletes, and never
  /// replaces a local case with an older copy of itself.
  ///
  /// The whole file is decoded before anything is written, so a damaged one
  /// changes nothing.
  static Future<RestoreResult> restore(CaseStore store, String raw) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('文件不是有效的 JSON，可能不完整。');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] != 'bazi-app.cases' ||
        decoded['cases'] is! List) {
      throw const FormatException('这不是本应用导出的案例库文件。');
    }
    final List<CaseRecord> incoming;
    try {
      incoming = [
        for (final c in decoded['cases'] as List)
          CaseRecord.fromJson(c as Map<String, dynamic>),
      ];
    } catch (_) {
      throw const FormatException('文件内容不完整，无法恢复。');
    }

    final local = {for (final c in await store.all()) c.id: c};
    var added = 0, updated = 0, unchanged = 0;
    for (final r in incoming) {
      final mine = local[r.id];
      if (mine == null) {
        await store.save(r);
        added++;
        continue;
      }
      final merged = _merge(mine, r);
      if (merged == null) {
        unchanged++;
      } else {
        await store.save(merged);
        updated++;
      }
    }
    final rules = decoded['customRules'];
    return RestoreResult(
      added: added,
      updated: updated,
      unchanged: unchanged,
      customRules: rules is Map<String, dynamic> ? rules : null,
    );
  }

  /// The later-reviewed copy wins; questions only the other one holds are
  /// kept as well. Null when [mine] already has everything.
  static CaseRecord? _merge(CaseRecord mine, CaseRecord theirs) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final theirsNewer = (theirs.lastReviewedAt ?? epoch)
        .isAfter(mine.lastReviewedAt ?? epoch);
    final base = theirsNewer ? theirs : mine;
    final other = theirsNewer ? mine : theirs;
    final ids = {for (final c in base.claims) c.id};
    final extra = [
      for (final c in other.claims)
        if (!ids.contains(c.id)) c,
    ];
    if (!theirsNewer && extra.isEmpty) return null;
    return base.copyWith(claims: [...base.claims, ...extra]);
  }

  static const _countKey = 'cases_backup_count';

  /// How many cases have been added since the last backup (or since the
  /// reminder was last dismissed).
  static Future<int> unsavedSince(int currentCount) async {
    final prefs = await SharedPreferences.getInstance();
    return currentCount - (prefs.getInt(_countKey) ?? 0);
  }

  static Future<void> markBackedUp(int count) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_countKey, count);
  }

  /// Remind once this many cases exist only on this device.
  static const int kRemindAfter = 15;
}
