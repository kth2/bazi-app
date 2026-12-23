import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/analysis/bazi_analysis_service.dart';
import '../../core/analysis/reasoning_report.dart';
import '../../core/cases/case_backup.dart';
import '../../core/cases/case_journal.dart';
import '../../core/cases/case_record.dart';
import '../../core/models/chart_result.dart';
import '../../providers/ai_provider.dart';
import '../../providers/case_provider.dart';
import '../../providers/analysis_provider.dart';
import '../../providers/chart_provider.dart';
import '../../providers/custom_rules_provider.dart';
import '../../services/ai_service.dart';
import '../../theme.dart';
import '../cases/case_detail_page.dart';
import '../settings/settings_sheet.dart';
import 'answer_card.dart';

/// AI reading for 整体命局 / 大运 / 流年 / 流月 / 流日: free-form questions,
/// and an analysis in four life categories.
///
/// The two are independent. Asking used to wait behind the analysis, so a
/// quota error on something nobody asked for also blocked the question.
class AiAnalysisPage extends ConsumerStatefulWidget {
  final DecadeData? decade;
  final FlowYearData? year;
  final FlowMonthData? month;
  final FlowDayData? day;

  /// Whether to run the four-part analysis on opening. Off when the user came
  /// to ask: it costs an AI call, and a button on the page still offers it.
  final bool autoAnalyze;

  const AiAnalysisPage({
    super.key,
    this.decade,
    this.year,
    this.month,
    this.day,
    this.autoAnalyze = true,
  });

  @override
  ConsumerState<AiAnalysisPage> createState() => _AiAnalysisPageState();
}

class _AiAnalysisPageState extends ConsumerState<AiAnalysisPage> {
  final _questionController = TextEditingController();

  /// Newest first.
  final List<AnswerEntry> _answers = [];
  bool _asking = false;
  String? _qaError;

  bool _analyzing = false;
  ScopedAnalysis? _latest;
  Object? _analysisError;

  /// Bumped when answers are re-read, so their cards rebuild from scratch.
  int _revision = 0;

  /// The case this page's answers live in, once there is one.
  String? _caseId;
  bool _savingCase = false;

  /// Held rather than read on demand: feedback typed just before leaving is
  /// saved while the page is being disposed, when `ref` can no longer be used.
  late final CaseJournal _journal =
      CaseJournal(ref.read(caseRepositoryProvider));

  String get _scopeTitle => BaziAnalysisService.scopeLabel(
        decade: widget.decade,
        year: widget.year,
        month: widget.month,
        day: widget.day,
      );

  @override
  void initState() {
    super.initState();
    _journal;
    if (widget.autoAnalyze) _analyze();
    _loadEarlier();
  }

  @override
  void dispose() {
    _questionController.dispose();
    super.dispose();
  }

  Future<int> _ruleRevision() async =>
      (await ref.read(customRuleStoreProvider).load()).revision;

  /// Questions already asked about this chart and scope, so coming back
  /// continues the conversation instead of starting from an empty page.
  Future<void> _loadEarlier() async {
    final chart = ref.read(chartResultProvider);
    if (chart == null) return;
    try {
      final existing = await _journal.find(
        baziString: chart.baziString,
        gender: chart.input.gender,
        scopeLabel: _scopeTitle,
        engineVersion: BaziAnalysisService.kEngineVersion,
        ruleRevision: await _ruleRevision(),
      );
      if (existing == null || !mounted) return;
      setState(() {
        _caseId = existing.id;
        final shown = {for (final a in _answers) a.question};
        _answers.addAll([
          for (final c in existing.claims.reversed)
            if (c.kind == ClaimKind.qa && !shown.contains(c.title))
              AnswerEntry(
                question: c.title,
                answer: c.detail,
                verdict: c.verdict,
                note: c.note,
              ),
        ]);
      });
    } catch (_) {
      // Earlier answers are a convenience; the page works without them.
    }
  }

  Future<void> _ask() async {
    final q = _questionController.text.trim();
    if (q.isEmpty || _asking) return;
    final chart = ref.read(chartResultProvider);
    if (chart == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _asking = true;
      _qaError = null;
    });
    final service = ref.read(baziAnalysisServiceProvider);
    try {
      final rules = await ref.read(rulesProvider.future);
      final ans = await service.askQuestion(
        chart,
        rules,
        q,
        decade: widget.decade,
        year: widget.year,
        month: widget.month,
        day: widget.day,
      );
      if (!mounted) return;
      setState(() {
        // Asking again moves the earlier entry to the top, verdict and all.
        final i = _answers.indexWhere((a) => a.question == ans.question);
        final entry = i >= 0
            ? _answers.removeAt(i)
            : AnswerEntry(question: ans.question, answer: ans.answer);
        _answers.insert(0, entry);
        _questionController.clear();
      });
    } catch (e) {
      if (mounted) setState(() => _qaError = '$e');
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Future<void> _analyze() async {
    final chart = ref.read(chartResultProvider);
    if (chart == null || _analyzing) return;
    final service = ref.read(baziAnalysisServiceProvider);
    setState(() {
      _analyzing = true;
      _analysisError = null;
      _latest = null;
    });
    try {
      final rules = await ref.read(rulesProvider.future);
      final a = await (widget.day != null
          ? service.analyzeLiuRi(chart, rules, widget.decade!, widget.year!,
              widget.month!, widget.day!)
          : widget.month != null
              ? service.analyzeLiuYue(chart, rules, widget.decade!,
                  widget.year!, widget.month!)
              : widget.year != null
                  ? service.analyzeLiuNian(
                      chart, rules, widget.decade, widget.year!)
                  : widget.decade != null
                      ? service.analyzeDaYun(chart, rules, widget.decade!)
                      : service.analyzeLife(chart, rules));
      if (mounted) setState(() => _latest = a);
    } catch (e) {
      if (mounted) setState(() => _analysisError = e);
    } finally {
      if (mounted) setState(() => _analyzing = false);
    }
  }

  Future<void> _refresh() async {
    final chart = ref.read(chartResultProvider);
    if (chart != null) await BaziAnalysisService.clearCacheFor(chart);
    await _analyze();
  }

  /// Puts this page into the journal: the analysis if there is one, and
  /// [questions] (every question on the page by default).
  Future<({CaseRecord record, bool created, int addedQa})?> _store(
      {List<AnswerEntry>? questions}) async {
    final chart = ref.read(chartResultProvider);
    if (chart == null) return null;
    final rules = await ref.read(rulesProvider.future);
    final revision = await _ruleRevision();
    final list = questions ?? _answers.reversed.toList();
    final result = await _journal.record(
      report: () => ReasoningReport.build(
        chart,
        rules,
        decade: widget.decade,
        year: widget.year,
        month: widget.month,
        day: widget.day,
      ),
      input: chart.input,
      baziString: chart.baziString,
      scopeLabel: _scopeTitle,
      engineVersion: BaziAnalysisService.kEngineVersion,
      ruleRevision: revision,
      aiText: _latest?.rawText ?? '',
      qa: [for (final a in list) (a.question, a.answer)],
    );
    if (result.created) CaseBackup.requestPersistence().ignore();
    if (mounted) setState(() => _caseId = result.record.id);
    return result;
  }

  Future<void> _saveCase() async {
    if (_savingCase) return;
    setState(() => _savingCase = true);
    try {
      final r = await _store();
      if (r == null || !mounted) return;
      setState(() {
        for (final a in _answers) {
          a.saved = true;
        }
      });
      _snack(
        r.created
            ? '已存入案例库，待此${_dueHint(r.record)}后回填实际结果'
            : r.addedQa > 0
                ? '已补记 ${r.addedQa} 条问答到此案例'
                : '此命局的「$_scopeTitle」已在案例库中',
        r.record.id,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存案例失败：$e')));
    } finally {
      if (mounted) setState(() => _savingCase = false);
    }
  }

  /// Records a verdict or feedback on one answer, saving the case first if
  /// this is the first thing kept from the page.
  Future<void> _judge(AnswerEntry a, {ClaimVerdict? verdict, String? note}) async {
    try {
      var id = _caseId;
      if (!a.saved || id == null) {
        id = (await _store(questions: [a]))?.record.id;
        if (id == null) return;
        a.saved = true;
      }
      await _journal.judge(id, a.question, verdict: verdict, note: note);
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$e')));
    }
  }

  /// Verdicts can be changed on the case page too, so re-read them on return.
  Future<void> _openCase() async {
    final id = _caseId;
    if (id == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CaseDetailPage(caseId: id)),
    );
    if (!mounted) return;
    final r = await _journal.store.byId(id);
    if (!mounted) return;
    setState(() {
      _revision++;
      for (final a in _answers) {
        final c = r?.claims
            .where((c) => c.id == CaseRecord.qaIdFor(a.question))
            .firstOrNull;
        a.saved = c != null;
        a.verdict = c?.verdict ?? ClaimVerdict.unverified;
        a.note = c?.note ?? '';
      }
      if (r == null) _caseId = null;
    });
  }

  String _dueHint(CaseRecord r) {
    if (r.reviewDueAt == null) return '命局验证';
    final d = r.reviewDueAt!;
    return '期（至 ${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}）过去';
  }

  void _snack(String message, String caseId) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: '查看',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CaseDetailPage(caseId: caseId),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已复制'), duration: Duration(seconds: 1)));
  }

  @override
  Widget build(BuildContext context) {
    final chart = ref.watch(chartResultProvider);
    if (chart == null) {
      return const Scaffold(body: Center(child: Text('尚未排盘')));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('AI 解读 · $_scopeTitle'),
        actions: [
          // Shown once they can do something: greyed out on this red bar they
          // read as smudges.
          if (_latest != null || _answers.isNotEmpty)
            IconButton(
              icon: _savingCase
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.bookmark_add_outlined),
              tooltip: '存为案例（含问答，日后回填实际结果）',
              onPressed: _savingCase ? null : _saveCase,
            ),
          if (_latest != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '重新分析',
              onPressed: _refresh,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text('${chart.baziString} · '
              '${chart.input.gender.name == 'male' ? '男命' : '女命'}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w600)),
          _buildQaSection(),
          ..._buildAnalysis(),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '内容由 AI 参考古典命理与真实案例生成，仅供参考。',
              style: TextStyle(
                  fontSize: 12, color: kInkBlack.withValues(alpha: 0.6)),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildAnalysis() {
    Widget card(List<Widget> children) => Card(
          margin: const EdgeInsets.only(top: 12),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: children),
          ),
        );

    if (_analyzing) {
      return [
        card(const [
          CircularProgressIndicator(),
          SizedBox(height: 14),
          Text('正在写四项分析，约需半分钟…\n可以先在上面提问，不必等它',
              textAlign: TextAlign.center, style: TextStyle(height: 1.6)),
        ]),
      ];
    }

    final err = _analysisError;
    if (err != null) {
      final needsSettings = err is AiException && err.message.contains('设置');
      return [
        card([
          Text('$err', textAlign: TextAlign.center),
          const SizedBox(height: 14),
          if (needsSettings) ...[
            FilledButton(
              onPressed: () async {
                await showAiSettingsSheet(context);
                await _analyze();
              },
              child: const Text('打开 AI 设置'),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton(
              onPressed: _analyze, child: const Text('重试')),
        ]),
      ];
    }

    final a = _latest;
    if (a == null) {
      return [
        card([
          const Text('四项分析：事业财富、婚姻感情、学习发展、健康',
              textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _analyze,
            icon: const Icon(Icons.auto_awesome, size: 18),
            label: const Text('生成四项分析'),
          ),
        ]),
      ];
    }

    final sections = <(String, String)>[
      ('一、事业财富', a.careerWealth),
      ('二、婚姻感情', a.marriage),
      ('三、学习/发展', a.studyGrowth),
      ('四、健康分析', a.health),
    ];
    return [
      if (a.patternSummary.isNotEmpty)
        Card(
          margin: const EdgeInsets.only(top: 12),
          color: cardTint(kPrimaryRed, 0.05),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(a.patternSummary,
                style: const TextStyle(
                    fontSize: 13, height: 1.6, fontWeight: FontWeight.w600)),
          ),
        ),
      for (final (title, body) in sections)
        if (body.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(title,
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: kPrimaryRed)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.copy, size: 18),
                        tooltip: '复制$title',
                        onPressed: () => _copy('$title\n$body'),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: SelectableText(body,
                        style: const TextStyle(fontSize: 15, height: 1.7)),
                  ),
                ],
              ),
            ),
          ),
    ];
  }

  /// Starting points for someone who does not know what to ask.
  List<String> get _suggestions => switch ((widget.year, widget.decade)) {
        (final y?, _) => [
            '${y.year}年财运如何？是进财还是破财？',
            '${y.year}年工作会有变动吗？',
            '${y.year}年感情婚姻如何？',
            '${y.year}年要注意哪些健康问题？',
          ],
        (_, final d?) => [
            '${d.ganZhi}运财运如何？哪几年最好？',
            '${d.ganZhi}运事业会往上走吗？',
            '${d.ganZhi}运感情婚姻如何？',
          ],
        _ => const [
            '这个八字的层次如何？',
            '适合上班还是自己做生意？',
            '婚姻如何？什么时候结婚？',
            '一生哪步大运最好？',
          ],
      };

  /// Free-form question input + accumulated answers.
  Widget _buildQaSection() {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      color: cardTint(kGoldAccent, 0.08),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('问 AI（$_scopeTitle）',
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: kPrimaryRed)),
            const SizedBox(height: 10),
            TextField(
              controller: _questionController,
              minLines: 2,
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              decoration: const InputDecoration(
                hintText: '输入问题，选择题可整段粘贴',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final q in _suggestions)
                  ActionChip(
                    label: Text(q, style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _questionController.text = q),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              icon: _asking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: kPaperCream))
                  : const Icon(Icons.send),
              label: Text(_asking ? '推演中…' : '提问'),
              onPressed: _asking ? null : _ask,
            ),
            if (_qaError != null) ...[
              const SizedBox(height: 10),
              Text(_qaError!,
                  style: const TextStyle(fontSize: 13, color: kPrimaryRed)),
              if (_qaError!.contains('设置'))
                TextButton(
                  onPressed: () => showAiSettingsSheet(context),
                  child: const Text('打开 AI 设置'),
                ),
            ],
            for (final a in _answers) ...[
              const SizedBox(height: 14),
              AnswerCard(
                key: ValueKey('$_revision ${a.question}'),
                entry: a,
                onVerdict: (v) => _judge(a, verdict: v),
                onNote: (t) => _judge(a, note: t),
                onCopy: () => _copy('${a.question}\n\n${a.answer}'),
                onOpenCase: _openCase,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
