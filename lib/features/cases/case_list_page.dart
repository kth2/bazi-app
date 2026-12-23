import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cases/case_backup.dart';
import '../../core/cases/case_export.dart';
import '../../core/cases/case_record.dart';
import '../../core/rules/custom_rules.dart';
import '../../providers/case_provider.dart';
import '../../providers/custom_rules_provider.dart';
import '../../theme.dart';
import 'case_detail_page.dart';
import 'case_stats_page.dart';
import 'rule_lab_page.dart';

/// 案例库 — every saved reading, and whether its outcome has been filled in.
class CaseListPage extends ConsumerStatefulWidget {
  const CaseListPage({super.key});

  @override
  ConsumerState<CaseListPage> createState() => _CaseListPageState();
}

enum _Filter { all, needsReview, reviewed }

class _CaseListPageState extends ConsumerState<CaseListPage> {
  _Filter _filter = _Filter.all;
  final _search = TextEditingController();

  /// Cases that exist only on this device, as of the last check.
  int _notBackedUp = 0;

  @override
  void initState() {
    super.initState();
    _checkBackup();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _checkBackup() async {
    final cases = await ref.read(caseListProvider.future);
    final n = await CaseBackup.unsavedSince(cases.length);
    if (mounted) setState(() => _notBackedUp = n);
  }

  /// Also how the reminder is dismissed: it returns after the next batch.
  Future<void> _markBackedUp() async {
    final cases = await ref.read(caseListProvider.future);
    await CaseBackup.markBackedUp(cases.length);
    if (mounted) setState(() => _notBackedUp = 0);
  }

  /// Every word typed has to appear somewhere in the case, so 「癸丑 破财」
  /// narrows rather than widens.
  bool _found(CaseRecord c) {
    final words = _search.text.trim().split(RegExp(r'\s+'));
    if (words.length == 1 && words.single.isEmpty) return true;
    final text = [
      c.title,
      c.baziString,
      c.scopeLabel,
      c.outcomeNote,
      c.structureSummary,
      for (final q in c.claims)
        if (q.kind == ClaimKind.qa || q.note.isNotEmpty) '${q.title} ${q.note}',
    ].join(' ');
    return words.every(text.contains);
  }

  Future<String> _export() async {
    final rules = await ref.read(customRuleStoreProvider).load();
    return CaseRecord.encodeExport(
      await ref.read(caseRepositoryProvider).all(),
      customRules: rules.rules.isEmpty ? null : rules.toJson(),
    );
  }

  Future<void> _restore() async {
    void say(String text) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text)));
    }

    try {
      final raw = await CaseBackup.pickFile();
      if (raw == null) return;
      final r = await CaseBackup.restore(ref.read(caseRepositoryProvider), raw);
      // 条例 come back only onto a device that has none, so restoring an old
      // file never overrides what was adopted here since.
      var rulesNote = '';
      final store = ref.read(customRuleStoreProvider);
      if (r.customRules != null && (await store.load()).rules.isEmpty) {
        await store.save(CustomRuleSet.fromJson(r.customRules!));
        ref.invalidate(customRuleSetProvider);
        rulesNote = '，自定义条例也已恢复';
      }
      CaseBackup.requestPersistence().ignore();
      // Everything here is in the file just read, so nothing is unsaved.
      final total = (await ref.read(caseRepositoryProvider).all()).length;
      if (total == r.added + r.updated + r.unchanged) {
        await CaseBackup.markBackedUp(total);
        if (mounted) setState(() => _notBackedUp = 0);
      }
      say('恢复完成：新增 ${r.added}，更新 ${r.updated}，'
          '已有 ${r.unchanged}$rulesNote');
    } on FormatException catch (e) {
      say(e.message);
    } catch (e) {
      say('恢复失败：$e');
    }
  }

  bool _matches(CaseRecord c, DateTime now) => switch (_filter) {
        _Filter.all => true,
        _Filter.needsReview => c.status(now) == CaseStatus.awaitingReview ||
            c.status(now) == CaseStatus.partiallyReviewed,
        _Filter.reviewed => c.status(now) == CaseStatus.reviewed,
      };

  Future<void> _downloadFile() async {
    final json = await _export();
    try {
      final message =
          await CaseExport.save(CaseExport.filenameFor(DateTime.now()), json);
      await _markBackedUp();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出失败：$e')));
    }
  }

  Future<void> _copyToClipboard() async {
    final json = await _export();
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('案例库 JSON 已复制到剪贴板')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(caseListProvider);
    final now = DateTime.now();

    return Scaffold(
      appBar: AppBar(
        title: const Text('案例库'),
        actions: [
          IconButton(
            icon: const Icon(Icons.auto_fix_high_outlined),
            tooltip: '条例修订（AI 反推）',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const RuleLabPage()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.insights_outlined),
            tooltip: '准确率统计',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CaseStatsPage()),
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            tooltip: '备份与恢复',
            onSelected: (v) => switch (v) {
              'file' => _downloadFile(),
              'restore' => _restore(),
              _ => _copyToClipboard(),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'file',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.download),
                  title: Text('备份案例库'),
                  subtitle: Text('下载文件，可保存或转发'),
                ),
              ),
              PopupMenuItem(
                value: 'restore',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.settings_backup_restore),
                  title: Text('从备份恢复'),
                  subtitle: Text('只会补充，不会删除现有案例'),
                ),
              ),
              PopupMenuItem(
                value: 'clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.copy),
                  title: Text('复制到剪贴板'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('读取案例库失败：$e')),
        data: (cases) {
          if (cases.isEmpty) return _EmptyState(onRestore: _restore);
          final shown = [
            for (final c in cases)
              if (_matches(c, now) && _found(c)) c
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_notBackedUp >= CaseBackup.kRemindAfter)
                _BackupReminder(
                  count: _notBackedUp,
                  onBackup: _downloadFile,
                  onLater: _markBackedUp,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜八字、问题、反馈',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: '清除',
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                ),
              ),
              _FilterBar(
                filter: _filter,
                counts: {
                  _Filter.all: cases.length,
                  _Filter.needsReview: cases
                      .where((c) =>
                          c.status(now) == CaseStatus.awaitingReview ||
                          c.status(now) == CaseStatus.partiallyReviewed)
                      .length,
                  _Filter.reviewed: cases
                      .where((c) => c.status(now) == CaseStatus.reviewed)
                      .length,
                },
                onChanged: (f) => setState(() => _filter = f),
              ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Text(_search.text.trim().isEmpty
                            ? '此分类下暂无案例'
                            : '没有找到「${_search.text.trim()}」'))
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: shown.length,
                        itemBuilder: (_, i) => _CaseCard(record: shown[i]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onRestore;

  const _EmptyState({required this.onRestore});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.inventory_2_outlined,
                  size: 48, color: kGoldAccent),
              const SizedBox(height: 16),
              const Text('还没有保存的案例',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text(
                '向 AI 提问后，在答案下面点\n'
                '「应验」或「未应验」，就会自动存到这里。',
                textAlign: TextAlign.center,
                style: TextStyle(height: 1.6),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onRestore,
                icon: const Icon(Icons.settings_backup_restore),
                label: const Text('从备份恢复'),
              ),
            ],
          ),
        ),
      );
}

/// The journal lives in this browser alone; say so before it is lost.
class _BackupReminder extends StatelessWidget {
  final int count;
  final VoidCallback onBackup;
  final VoidCallback onLater;

  const _BackupReminder({
    required this.count,
    required this.onBackup,
    required this.onLater,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
        decoration: BoxDecoration(
          color: kGoldAccent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('有 $count 个案例还没备份。案例只存在这台设备的浏览器里，'
                '清除数据或换手机就会丢失。',
                style: const TextStyle(fontSize: 13, height: 1.5)),
            Wrap(
              children: [
                TextButton(onPressed: onBackup, child: const Text('现在备份')),
                TextButton(onPressed: onLater, child: const Text('以后再说')),
              ],
            ),
          ],
        ),
      );
}

class _FilterBar extends StatelessWidget {
  final _Filter filter;
  final Map<_Filter, int> counts;
  final ValueChanged<_Filter> onChanged;

  const _FilterBar({
    required this.filter,
    required this.counts,
    required this.onChanged,
  });

  static const _labels = {
    _Filter.all: '全部',
    _Filter.needsReview: '待回填',
    _Filter.reviewed: '已回填',
  };

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        // Wrap, not Row: three chips carrying counts run about 90px past a
        // 320dp screen, and the one pushed off the edge was 「已回填」 — the
        // filter you need most once cases start coming due. Wrapping keeps
        // every chip reachable instead of hiding the last one.
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final f in _Filter.values)
              ChoiceChip(
                label: Text('${_labels[f]}（${counts[f] ?? 0}）'),
                selected: filter == f,
                onSelected: (_) => onChanged(f),
              ),
          ],
        ),
      );
}

class _CaseCard extends StatelessWidget {
  final CaseRecord record;

  const _CaseCard({required this.record});

  static const _statusColors = {
    CaseStatus.pending: Colors.blueGrey,
    CaseStatus.awaitingReview: kPrimaryRed,
    CaseStatus.partiallyReviewed: kGoldAccent,
    CaseStatus.reviewed: Color(0xFF2E7D32),
  };

  static const _verdictColors = {
    ClaimVerdict.hit: Color(0xFF2E7D32),
    ClaimVerdict.partial: Color(0xFF7A5A06),
    ClaimVerdict.miss: kPrimaryRed,
  };

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final status = record.status(now);
    final color = _statusColors[status]!;
    final rate = record.hitRate;
    // For a question someone asked, say how it went. 「应验率 0%」 in green on
    // an answer that was simply wrong said it badly.
    final judged = [
      for (final c in record.claims)
        if (c.kind == ClaimKind.qa && c.verdict.isScorable) c.verdict,
    ];
    final (String, Color)? answered = judged.isEmpty
        ? null
        : judged.length == 1
            ? (judged.single.label, _verdictColors[judged.single]!)
            : (
                '${judged.length} 问 '
                    '${judged.where((v) => v == ClaimVerdict.hit).length} 应验',
                kInkBlack,
              );
    final question = record.claims
        .where((c) => c.kind == ClaimKind.qa)
        .firstOrNull
        ?.title
        .replaceAll(RegExp(r'\s+'), ' ');

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CaseDetailPage(caseId: record.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      record.title.isEmpty ? record.scopeLabel : record.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusChip(label: status.label, color: color),
                ],
              ),
              const SizedBox(height: 6),
              // Only worth a line when the title was changed to something else.
              if (record.title != '${record.baziString} · ${record.scopeLabel}') ...[
                Text('${record.baziString} · ${record.scopeLabel}',
                    style: const TextStyle(fontSize: 13, color: kInkBlack)),
                const SizedBox(height: 4),
              ],
              // What was asked identifies a case; its 格局 summary does not.
              Text(
                question == null ? record.structureSummary : '问：$question',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 8),
              // Both halves are free text of unbounded length, and the
              // right-hand one carried the review count — so on a narrow
              // phone it was pushed clean off the card. Neither may be
              // rigid: the dates give way first, the count second.
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      '记于 ${_fmt(record.createdAt)}'
                      '${record.reviewDueAt == null ? '' : ' · 可回填于 ${_fmt(record.reviewDueAt!)}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      answered != null
                          ? answered.$1
                          : rate == null
                          ? '已判定 ${record.scoredCount}/${record.claims.length}'
                          : '应验率 ${(rate * 100).round()}%'
                              '（判定 ${record.scoredCount}/${record.claims.length}）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          fontSize: 12,
                          color: answered?.$2 ?? color,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// The 已回填 / 待回填 pill.
///
/// Its own widget so the label cannot be squeezed out of its own background:
/// a tight vertical padding clips CJK glyphs once the system text scale grows,
/// and an unbounded label eats the title's room. The scale is capped here and
/// nowhere else — the rest of the card scales normally.
class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusChip({required this.label, required this.color});

  /// Past this the pill stops growing; the text beside it keeps scaling.
  static const double _maxScale = 1.3;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        textScaler: TextScaler.linear(scale > _maxScale ? _maxScale : scale),
        style: TextStyle(
          fontSize: 12,
          // CJK glyphs overshoot a 4px vertical padding without this.
          height: 1.3,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
