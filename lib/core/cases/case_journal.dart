import '../analysis/reasoning_report.dart';
import '../models/birth_input.dart';
import 'case_record.dart';
import 'cases_db.dart';

/// Writes what happens on the AI page into the journal.
///
/// Answers can be judged where they are read, so several small writes to one
/// case can overlap. They run one at a time: each is a read-modify-write, and
/// two at once would drop whichever finished first.
class CaseJournal {
  final CaseStore store;
  CaseJournal(this.store);

  Future<void> _tail = Future.value();

  Future<T> _queued<T>(Future<T> Function() job) {
    final result = _tail.then((_) => job());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// The case this program (engine version + 条例 revision) already keeps for
  /// the chart and scope.
  ///
  /// A case from another version does not count: an answer appended to it
  /// would be scored as that version's.
  Future<CaseRecord?> find({
    required String baziString,
    required Gender gender,
    required String scopeLabel,
    required int engineVersion,
    required int ruleRevision,
  }) async {
    CaseRecord? newest;
    for (final c in await store.all()) {
      if (c.baziString == baziString &&
          c.input.gender == gender &&
          c.scopeLabel == scopeLabel &&
          c.engineVersion == engineVersion &&
          c.ruleRevision == ruleRevision &&
          (newest == null || c.createdAt.isAfter(newest.createdAt))) {
        newest = c;
      }
    }
    return newest;
  }

  /// Saves the reading, or adds [qa] and [aiText] to the case already kept
  /// for it. `addedQa` counts the questions that were new.
  Future<({CaseRecord record, bool created, int addedQa})> record({
    required ReasoningReport Function() report,
    required BirthInput input,
    required String baziString,
    required String scopeLabel,
    required int engineVersion,
    required int ruleRevision,
    List<(String, String)> qa = const [],
    String aiText = '',
  }) =>
      _queued(() async {
        final existing = await find(
          baziString: baziString,
          gender: input.gender,
          scopeLabel: scopeLabel,
          engineVersion: engineVersion,
          ruleRevision: ruleRevision,
        );
        if (existing != null) {
          final added = existing.newQaCount(qa);
          final fillText = existing.aiText.isEmpty && aiText.isNotEmpty;
          if (added == 0 && !fillText) {
            return (record: existing, created: false, addedQa: 0);
          }
          final merged = existing
              .withQa(qa)
              .copyWith(aiText: fillText ? aiText : existing.aiText);
          await store.save(merged);
          return (record: merged, created: false, addedQa: added);
        }
        final r = report();
        final fresh = CaseRecord.fromReport(
          r,
          id: 'case_${DateTime.now().microsecondsSinceEpoch}',
          title: '$baziString · $scopeLabel',
          scopeLabel: scopeLabel,
          engineVersion: engineVersion,
          ruleRevision: ruleRevision,
          aiText: aiText,
          reviewDueAt: CaseRecord.scopeEndOf(r.context),
          qa: qa,
        );
        await store.save(fresh);
        return (record: fresh, created: true, addedQa: qa.length);
      });

  /// Sets the verdict and/or feedback on one question of a saved case.
  Future<void> judge(
    String caseId,
    String question, {
    ClaimVerdict? verdict,
    String? note,
  }) =>
      _queued(() async {
        final r = await store.byId(caseId);
        if (r == null) return;
        final id = CaseRecord.qaIdFor(question);
        await store.save(r.copyWith(
          claims: [
            for (final c in r.claims)
              c.id == id ? c.copyWith(verdict: verdict, note: note) : c,
          ],
          lastReviewedAt: DateTime.now(),
        ));
      });
}
