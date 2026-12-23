import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/cases/case_record.dart';
import '../../theme.dart';

/// One question and its answer on the AI page, with whatever has been said
/// about how it turned out.
class AnswerEntry {
  final String question;
  final String answer;
  ClaimVerdict verdict;
  String note;

  /// Whether it is in the journal yet.
  bool saved;

  AnswerEntry({
    required this.question,
    required this.answer,
    ClaimVerdict? verdict,
    this.note = '',
  })  : verdict = verdict ?? ClaimVerdict.unverified,
        saved = verdict != null;
}

/// An answer that can be judged where it is read.
///
/// Recording an outcome used to mean saving a case, opening the journal and
/// scrolling past a dozen engine claims to find this question again. One tap
/// here does all of it.
class AnswerCard extends StatefulWidget {
  final AnswerEntry entry;
  final ValueChanged<ClaimVerdict> onVerdict;
  final ValueChanged<String> onNote;
  final VoidCallback onCopy;
  final VoidCallback onOpenCase;

  const AnswerCard({
    super.key,
    required this.entry,
    required this.onVerdict,
    required this.onNote,
    required this.onCopy,
    required this.onOpenCase,
  });

  @override
  State<AnswerCard> createState() => _AnswerCardState();
}

class _AnswerCardState extends State<AnswerCard> {
  late final _note = TextEditingController(text: widget.entry.note);
  Timer? _pending;

  @override
  void dispose() {
    // Feedback typed just before leaving still counts.
    if (_pending?.isActive ?? false) _flush();
    _note.dispose();
    super.dispose();
  }

  void _flush() {
    _pending?.cancel();
    final text = _note.text.trim();
    if (text == widget.entry.note) return;
    widget.entry.note = text;
    widget.onNote(text);
  }

  void _verdict(ClaimVerdict v) {
    final next =
        widget.entry.verdict == v ? ClaimVerdict.unverified : v;
    setState(() => widget.entry.verdict = next);
    widget.onVerdict(next);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final muted = kInkBlack.withValues(alpha: 0.65);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kInkBlack.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(e.question,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700)),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy, size: 18),
                tooltip: '复制问答',
                onPressed: widget.onCopy,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(height: 12),
                SelectableText(e.answer,
                    style: const TextStyle(fontSize: 15, height: 1.7)),
                const SizedBox(height: 12),
                Text('知道答案了？点一下就存进案例库',
                    style: TextStyle(fontSize: 12, color: muted)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final v in const [
                      ClaimVerdict.hit,
                      ClaimVerdict.partial,
                      ClaimVerdict.miss,
                    ])
                      ChoiceChip(
                        label: Text(v.label),
                        selected: e.verdict == v,
                        onSelected: (_) => _verdict(v),
                      ),
                    if (!e.saved)
                      ActionChip(
                        avatar: const Icon(Icons.schedule, size: 16),
                        label: const Text('先存着，以后再判'),
                        onPressed: () =>
                            widget.onVerdict(ClaimVerdict.unverified),
                      ),
                  ],
                ),
                if (e.saved) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _note,
                    minLines: 1,
                    maxLines: 6,
                    style: const TextStyle(fontSize: 14),
                    decoration: const InputDecoration(
                      labelText: '正确答案或反馈（自动保存）',
                      hintText: '例：答案是 B，原因…',
                      isDense: true,
                    ),
                    onChanged: (_) {
                      _pending?.cancel();
                      _pending =
                          Timer(const Duration(milliseconds: 700), _flush);
                    },
                    onTapOutside: (_) {
                      _flush();
                      FocusScope.of(context).unfocus();
                    },
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        _flush();
                        widget.onOpenCase();
                      },
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: const Text('已存入案例库，查看'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
