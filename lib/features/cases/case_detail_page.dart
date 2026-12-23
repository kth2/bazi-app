import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cases/case_export.dart';
import '../../core/cases/case_record.dart';
import '../../core/cases/case_replay.dart';
import '../../core/cases/choice_question.dart';
import '../../core/engine/chart_service.dart';
import '../../providers/birth_input_provider.dart';
import '../../providers/case_provider.dart';
import '../../theme.dart';
import '../ai/ai_analysis_page.dart';
import '../chart/chart_page.dart';

/// One saved case: what the engine claimed, and room to record what happened.
class CaseDetailPage extends ConsumerStatefulWidget {
  final String caseId;

  const CaseDetailPage({super.key, required this.caseId});

  @override
  ConsumerState<CaseDetailPage> createState() => _CaseDetailPageState();
}

class _CaseDetailPageState extends ConsumerState<CaseDetailPage> {
  CaseRecord? _record;
  late TextEditingController _outcome;
  late TextEditingController _title;
  final Map<String, TextEditingController> _notes = {};
  bool _dirty = false;
  bool _loading = true;

  /// Q&A answers are long; they start collapsed.
  final Set<String> _expandedQa = {};

  @override
  void initState() {
    super.initState();
    _outcome = TextEditingController();
    _title = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _outcome.dispose();
    _title.dispose();
    for (final c in _notes.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final r = await ref.read(caseRepositoryProvider).byId(widget.caseId);
    if (!mounted) return;
    setState(() {
      _record = r;
      _loading = false;
      if (r != null) {
        _outcome.text = r.outcomeNote;
        _title.text = r.title;
        for (final c in r.claims) {
          (_notes[c.id] ??= TextEditingController()).text = c.note;
        }
      }
    });
  }

  void _setVerdict(PredictedClaim claim, ClaimVerdict v) {
    final r = _record!;
    setState(() {
      _record = r.copyWith(
        claims: [
          for (final c in r.claims)
            c.id == claim.id ? c.copyWith(verdict: v) : c,
        ],
      );
      _dirty = true;
    });
  }

  /// Tapping the chip the text already implies clears the override, so the
  /// claim goes back to following the text.
  void _setLean(PredictedClaim claim, OptionLean lean) {
    final r = _record!;
    final inferred = claim.choice?.lean ?? OptionLean.none;
    setState(() {
      _record = r.copyWith(
        claims: [
          for (final c in r.claims)
            if (c.id != claim.id)
              c
            else if (lean == inferred)
              c.copyWith(clearLeanOverride: true)
            else
              c.copyWith(leanOverride: lean),
        ],
      );
      _dirty = true;
    });
  }

  /// Which way the AI's pick leaned, read from the text and correctable.
  ///
  /// Feeds the 选择题 baseline in 准确率统计. Shown on every 问答 claim so a
  /// wrong automatic reading is visible where it can be fixed.
  Widget _leanRow(PredictedClaim claim) {
    final lean = claim.lean;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            claim.leanIsInferred ? 'AI 所选（自动识别）' : 'AI 所选（已手动设定）',
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
          for (final l in OptionLean.values)
            ChoiceChip(
              label: Text(l.label, style: const TextStyle(fontSize: 11)),
              visualDensity: VisualDensity.compact,
              selected: lean == l,
              onSelected: (_) => _setLean(claim, l),
            ),
        ],
      ),
    );
  }

  /// Loads the case's birth data into 排盘, so the chart can be studied (or
  /// asked about again) without typing the date back in.
  void _openChart(CaseRecord r) {
    ref.read(birthInputProvider.notifier).state = r.input;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ChartPage()));
  }

  /// Straight to the AI page at the case's own 大运/流年, to ask more
  /// questions there. Answers saved from it join this case only if the
  /// engine version and 条例 revision still match; otherwise they start a
  /// new case, so they are scored against the program that gave them.
  Future<void> _openScope(CaseRecord r) async {
    final scope =
        CaseReplay.scopeOf(ChartService.compute(r.input), r.scopeLabel);
    if (scope == null) return;
    // Settle this page first: the AI page writes to the same case.
    if (_dirty) await _save();
    if (!mounted) return;
    ref.read(birthInputProvider.notifier).state = r.input;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AiAnalysisPage(
        decade: scope.decade,
        year: scope.year,
        autoAnalyze: false,
      ),
    ));
    // Questions asked and judged there are now part of this case. Without
    // re-reading, the next save here would write the old copy back over them.
    if (mounted) await _load();
  }

  Future<void> _pickActualDate(PredictedClaim claim) async {
    final r = _record!;
    final initial = claim.actualDate ?? claim.windowStart ?? r.createdAt;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(r.createdAt.year - 100),
      lastDate: DateTime(DateTime.now().year + 100),
      helpText: '实际发生日期',
    );
    if (picked == null) return;
    setState(() {
      _record = r.copyWith(
        claims: [
          for (final c in r.claims)
            c.id == claim.id ? c.copyWith(actualDate: picked) : c,
        ],
      );
      _dirty = true;
    });
  }

  Future<void> _save() async {
    final r = _record;
    if (r == null) return;
    final updated = r.copyWith(
      title: _title.text.trim(),
      outcomeNote: _outcome.text.trim(),
      claims: [
        for (final c in r.claims)
          c.copyWith(note: _notes[c.id]?.text.trim() ?? c.note),
      ],
      lastReviewedAt: DateTime.now(),
    );
    await ref.read(caseRepositoryProvider).save(updated);
    if (!mounted) return;
    setState(() {
      _record = updated;
      _dirty = false;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已保存回填结果')));
  }

  /// Exports just this case, in the same envelope the whole-journal export
  /// uses, so a single shared file reads back the same way.
  Future<void> _exportThisCase() async {
    final r = _record;
    if (r == null) return;
    try {
      final message = await CaseExport.save(
        CaseExport.filenameForCase(r.baziString, DateTime.now()),
        CaseRecord.encodeExport([r]),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出失败：$e')));
    }
  }

  /// Asked on the way out with unsaved changes, which used to vanish.
  Future<void> _confirmLeave() async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('回填还没保存'),
        content: const Text('要保存再离开吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('不保存')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存并离开')),
        ],
      ),
    );
    if (choice == null || !mounted) return; // tapped outside: stay
    if (choice) await _save();
    if (!mounted) return;
    setState(() => _dirty = false);
    // The pop has to wait for PopScope to rebuild as poppable.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除此案例？'),
        content: const Text('回填的实际结果也会一并删除，且无法恢复。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kPrimaryRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(caseRepositoryProvider).delete(widget.caseId);
    if (!mounted) return;
    setState(() => _dirty = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }
    final r = _record;
    if (r == null) {
      return const Scaffold(body: Center(child: Text('案例不存在或已删除')));
    }

    final byKind = <ClaimKind, List<PredictedClaim>>{};
    for (final c in r.claims) {
      byKind.putIfAbsent(c.kind, () => []).add(c);
    }

    final qa = byKind[ClaimKind.qa] ?? const <PredictedClaim>[];
    final engineKinds = [
      for (final k in ClaimKind.values)
        if (k != ClaimKind.qa && byKind[k] != null) k,
    ];

    Widget kindLabel(ClaimKind kind) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(kind.label,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: kPrimaryRed)),
        );

    final scaffold = Scaffold(
      appBar: AppBar(
        title: Text(r.title.isEmpty ? '案例回填' : r.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.grid_view_outlined),
            tooltip: '在排盘中打开',
            onPressed: () => _openChart(r),
          ),
          IconButton(
            icon: const Icon(Icons.download),
            tooltip: '导出此案例为 JSON 文件',
            onPressed: _exportThisCase,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '删除案例',
            onPressed: _confirmDelete,
          ),
        ],
      ),
      floatingActionButton: _dirty
          ? FloatingActionButton.extended(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text('保存回填'),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
        children: [
          _header(r),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: const InputDecoration(
              labelText: '案例名称',
              hintText: '例：客户A · 2026 流年',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => setState(() => _dirty = true),
          ),
          const SizedBox(height: 16),
          // The question someone actually asked comes first. The engine's own
          // ten-odd claims fold away behind it — they used to sit on top, so
          // settling one answer meant scrolling past all of them.
          if (qa.isNotEmpty) ...[
            kindLabel(ClaimKind.qa),
            for (final claim in qa) _claimCard(claim),
          ],
          if (engineKinds.isNotEmpty)
            if (qa.isEmpty)
              for (final kind in engineKinds) ...[
                kindLabel(kind),
                for (final claim in byKind[kind]!) _claimCard(claim),
              ]
            else
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                title: Text('引擎推演条目（${r.claims.length - qa.length} 条，可不填）',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700)),
                children: [
                  for (final kind in engineKinds) ...[
                    Align(
                        alignment: Alignment.centerLeft,
                        child: kindLabel(kind)),
                    for (final claim in byKind[kind]!) _claimCard(claim),
                  ],
                ],
              ),
          const SizedBox(height: 16),
          const Text('本期实际情况总述',
              style:
                  TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextField(
            controller: _outcome,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: '这段时间实际发生了什么？与推演相符或不符之处，'
                  '越具体越便于日后复盘。',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() => _dirty = true),
          ),
          if (r.aiText.isNotEmpty) ...[
            const SizedBox(height: 16),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('当时的 AI 批文',
                  style:
                      TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(r.aiText,
                      style: const TextStyle(fontSize: 13, height: 1.7)),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: scaffold,
    );
  }

  Widget _header(CaseRecord r) {
    final rate = r.hitRate;
    return Card(
      color: cardTint(kPrimaryRed, 0.05),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${r.baziString} · ${r.scopeLabel}',
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(r.structureSummary,
                style: const TextStyle(fontSize: 12, height: 1.6)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _openChart(r),
                  icon: const Icon(Icons.grid_view_outlined, size: 16),
                  label: const Text('打开命盘'),
                ),
                if (_scopeReachable(r))
                  OutlinedButton.icon(
                    onPressed: () => _openScope(r),
                    icon: const Icon(Icons.chat_outlined, size: 16),
                    label: Text('继续问「${_shortScope(r.scopeLabel)}」'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '记录于 ${_fmt(r.createdAt)}｜推演引擎 v${r.engineVersion}'
              '${rate == null ? '' : '｜应验率 ${(rate * 100).round()}%'}',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            if (r.engineVersion != 0) ...[
              const SizedBox(height: 4),
              const Text(
                '回填结果不会自动修改命理规则或权重；只有在「条例修订」里经回测、由你确认采用的条例才会生效。',
                style: TextStyle(fontSize: 11, color: Colors.black54),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 整体命局 / 大运 / 流年 scopes can be reopened; 流月/流日 cannot yet.
  static bool _scopeReachable(CaseRecord r) =>
      r.scopeLabel.startsWith('整体命局') ||
      r.scopeLabel.startsWith('大运') ||
      r.scopeLabel.startsWith('流年');

  /// 大运 庚寅（21-30岁） → 大运 庚寅, so the button stays short on a phone.
  static String _shortScope(String label) {
    final i = label.indexOf('（');
    return i > 0 ? label.substring(0, i) : label;
  }

  /// The question/answer body of a 问答 claim.
  ///
  /// Rendered as readable prose rather than the small caption used for engine
  /// basis chains — an AI answer is several paragraphs and is the thing the
  /// user is actually judging.
  Widget _qaBody(PredictedClaim claim) {
    final expanded = _expandedQa.contains(claim.id);
    final answer = claim.detail;
    final isLong = answer.length > 240;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: kPrimaryRed.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(6),
          ),
          child: SelectableText(
            answer.isEmpty ? '（无回答）' : answer,
            maxLines: expanded || !isLong ? null : 4,
            style: const TextStyle(fontSize: 13, height: 1.7),
          ),
        ),
        if (isLong)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => setState(() {
                if (expanded) {
                  _expandedQa.remove(claim.id);
                } else {
                  _expandedQa.add(claim.id);
                }
              }),
              child: Text(expanded ? '收起' : '展开全文',
                  style: const TextStyle(fontSize: 12)),
            ),
          ),
      ],
    );
  }

  Widget _claimCard(PredictedClaim claim) {
    final inWindow = claim.landedInWindow;
    final isQa = claim.kind == ClaimKind.qa;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isQa)
                  const Padding(
                    padding: EdgeInsets.only(right: 6, top: 1),
                    child: Text('问',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: kPrimaryRed)),
                  ),
                Expanded(
                  child: Text(claim.title,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                if (claim.polarity != null)
                  Text(claim.polarity!,
                      style: const TextStyle(
                          fontSize: 12, color: Colors.black54)),
                if (claim.confidence > 0) ...[
                  const SizedBox(width: 8),
                  Text('${(claim.confidence * 100).round()}%',
                      style: const TextStyle(
                          fontSize: 12, color: kGoldAccent)),
                ],
              ],
            ),
            if (claim.windowStart != null && claim.windowEnd != null) ...[
              const SizedBox(height: 4),
              Text('预测窗口：${_fmt(claim.windowStart!)} ~ ${_fmt(claim.windowEnd!)}',
                  style:
                      const TextStyle(fontSize: 11, color: Colors.black54)),
            ],
            if (isQa) ...[
              const SizedBox(height: 8),
              _qaBody(claim),
              _leanRow(claim),
            ] else if (claim.detail.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(claim.detail,
                  style: const TextStyle(
                      fontSize: 11, height: 1.6, color: Colors.black54)),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: [
                for (final v in const [
                  ClaimVerdict.hit,
                  ClaimVerdict.partial,
                  ClaimVerdict.miss,
                  ClaimVerdict.unclear,
                ])
                  ChoiceChip(
                    label: Text(v.label, style: const TextStyle(fontSize: 12)),
                    selected: claim.verdict == v,
                    onSelected: (sel) => _setVerdict(
                        claim, sel ? v : ClaimVerdict.unverified),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () => _pickActualDate(claim),
                  icon: const Icon(Icons.event, size: 16),
                  label: Text(
                    claim.actualDate == null
                        ? '标记实际发生日期'
                        : '实际：${_fmt(claim.actualDate!)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (inWindow != null)
                  Text(
                    inWindow ? '落在窗口内' : '落在窗口外',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: inWindow ? const Color(0xFF2E7D32) : kPrimaryRed,
                    ),
                  ),
              ],
            ),
            TextField(
              controller: _notes[claim.id],
              maxLines: 2,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: isQa ? '这个回答后来准不准？' : '实际发生了什么？',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() => _dirty = true),
            ),
          ],
        ),
      ),
    );
  }

  static String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
