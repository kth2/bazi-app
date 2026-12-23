import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:bazi_app/core/analysis/reasoning_report.dart';
import 'package:bazi_app/core/cases/case_backup.dart';
import 'package:bazi_app/core/cases/case_journal.dart';
import 'package:bazi_app/core/cases/case_record.dart';
import 'package:bazi_app/core/engine/chart_service.dart';

import 'support/memory_case_store.dart';

PredictedClaim q(String title,
        {ClaimVerdict v = ClaimVerdict.unverified, String note = ''}) =>
    CaseRecord.qaClaim(title, '答案：A').copyWith(verdict: v, note: note);

CaseRecord rec(String id, List<PredictedClaim> claims, {DateTime? reviewed}) =>
    CaseRecord(
      id: id,
      title: id,
      input: kTestInput,
      baziString: '己巳 丙子 丙寅 甲午',
      scopeLabel: '整体命局',
      engineVersion: 12,
      structureSummary: '',
      claims: claims,
      createdAt: DateTime(2026),
      lastReviewedAt: reviewed,
    );

void main() {
  group('restore', () {
    test('an export reads back whole onto an empty device', () async {
      final a = rec('a', [q('一？', v: ClaimVerdict.miss, note: '答案是B')]);
      final raw = CaseRecord.encodeExport([a, rec('b', [])],
          customRules: {'revision': 2, 'rules': []});
      final store = MemoryCaseStore();
      final r = await CaseBackup.restore(store, raw);
      expect((r.added, r.updated, r.unchanged), (2, 0, 0));
      expect(r.customRules!['revision'], 2);
      final back = store.items['a']!.claims.single;
      expect(back.verdict, ClaimVerdict.miss);
      expect(back.note, '答案是B');
    });

    test('an older copy never overwrites newer feedback', () async {
      final store = MemoryCaseStore(
          [rec('a', [q('一？', v: ClaimVerdict.hit)], reviewed: DateTime(2026, 5))]);
      final r = await CaseBackup.restore(
          store,
          CaseRecord.encodeExport(
              [rec('a', [q('一？')], reviewed: DateTime(2026, 2))]));
      expect(r.unchanged, 1);
      expect(store.items['a']!.claims.single.verdict, ClaimVerdict.hit);
    });

    test('a newer copy wins, keeping questions only this device has',
        () async {
      final store = MemoryCaseStore([
        rec('a', [q('一？'), q('只在本机？', note: 'x')],
            reviewed: DateTime(2026, 2)),
      ]);
      final r = await CaseBackup.restore(
          store,
          CaseRecord.encodeExport([
            rec('a', [q('一？', v: ClaimVerdict.miss)],
                reviewed: DateTime(2026, 5)),
          ]));
      expect(r.updated, 1);
      final claims = store.items['a']!.claims;
      expect(claims.map((c) => c.title), ['一？', '只在本机？']);
      expect(claims.first.verdict, ClaimVerdict.miss);
    });

    test('a wrong or damaged file changes nothing and says why', () async {
      final store = MemoryCaseStore();
      final half = {
        'format': 'bazi-app.cases',
        'cases': [
          rec('a', []).toJson(),
          {'id': 'broken'},
        ],
      };
      for (final raw in ['{"cases": [', '{"format":"other"}', jsonEncode(half)]) {
        await expectLater(CaseBackup.restore(store, raw),
            throwsA(isA<FormatException>()));
      }
      expect(store.items, isEmpty);
    });
  });

  group('CaseJournal', () {
    Future<({CaseRecord record, bool created, int addedQa})> put(
            CaseJournal j, List<(String, String)> qa,
            {int engine = 12, String aiText = ''}) =>
        j.record(
          report: () =>
              ReasoningReport.build(ChartService.compute(kTestInput), const []),
          input: kTestInput,
          baziString: ChartService.compute(kTestInput).baziString,
          scopeLabel: '整体命局',
          engineVersion: engine,
          ruleRevision: 0,
          qa: qa,
          aiText: aiText,
        );

    test('overlapping writes to one case all survive', () async {
      final store = MemoryCaseStore();
      final j = CaseJournal(store);
      final first = await put(j, [('一？', 'A')]);
      await Future.wait([
        put(j, [('二？', 'B')]),
        j.judge(first.record.id, '一？', verdict: ClaimVerdict.miss),
        j.judge(first.record.id, '一？', note: '答案是B'),
        put(j, [('三？', 'C')]),
      ]);
      expect(store.items, hasLength(1));
      final qa = [
        for (final c in store.items.values.single.claims)
          if (c.kind == ClaimKind.qa) c,
      ];
      expect(qa.map((c) => c.title), ['一？', '二？', '三？']);
      expect(qa.first.verdict, ClaimVerdict.miss);
      expect(qa.first.note, '答案是B');
    });

    test('another engine version gets its own case', () async {
      final store = MemoryCaseStore();
      final j = CaseJournal(store);
      await put(j, [('一？', 'A')], engine: 11);
      final r = await put(j, [('一？', 'A')]);
      expect(r.created, isTrue);
      expect(store.items, hasLength(2));
    });

    test('an analysis written later fills in, and is not replaced', () async {
      final store = MemoryCaseStore();
      final j = CaseJournal(store);
      await put(j, [('一？', 'A')]);
      await put(j, const [], aiText: '批文');
      await put(j, const [], aiText: '另一篇');
      expect(store.items.values.single.aiText, '批文');
    });
  });
}
