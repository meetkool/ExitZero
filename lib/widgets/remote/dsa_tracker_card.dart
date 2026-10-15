import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/dsa_tracker_store.dart';

/// A daily driver for grinding a DSA sheet.
///
/// Deliberately not a question list. Which problems are on a sheet, and in
/// what order, is somebody else's curation; what is yours is whether you
/// could do it unaided and what the trick turned out to be. So this counts
/// against whatever sheet you are following and remembers your own notes,
/// which means it works for any of them.
///
/// The finish date is computed from the last fortnight of actual days, not
/// from the target. A plan that assumes you hit your target every day is
/// the one thing guaranteed to be wrong.
class DsaTrackerCard extends StatefulWidget {
  final double height;
  final Color accent;

  /// How many questions are in the sheet you are working through.
  final int sheetSize;

  /// How many new ones you mean to do each day.
  final int dailyTarget;

  /// Average minutes a question, used for the hours-left estimate.
  final int minutesPerQuestion;

  const DsaTrackerCard({
    super.key,
    this.height = 260,
    this.accent = const Color(0xFFF77F00),
    this.sheetSize = 455,
    this.dailyTarget = 3,
    this.minutesPerQuestion = 50,
  });

  @override
  State<DsaTrackerCard> createState() => _DsaTrackerCardState();
}

class _DsaTrackerCardState extends State<DsaTrackerCard> {
  DsaState? _state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await DsaTrackerStore.load();
    if (!mounted) return;
    setState(() => _state = loaded);
  }

  Future<void> _persist() async {
    final s = _state;
    if (s == null) return;
    await DsaTrackerStore.save(s);
  }

  Future<void> _solvedOne() async {
    final s = _state;
    if (s == null) return;
    final key = DsaTrackerStore.key(DsaTrackerStore.today());
    setState(() {
      s.solved++;
      s.perDay[key] = (s.perDay[key] ?? 0) + 1;
    });
    HapticFeedback.mediumImpact();
    await _persist();
  }

  Future<void> _undoOne() async {
    final s = _state;
    if (s == null) return;
    final key = DsaTrackerStore.key(DsaTrackerStore.today());
    final todayCount = s.perDay[key] ?? 0;
    if (s.solved == 0 && todayCount == 0) return;
    setState(() {
      if (s.solved > 0) s.solved--;
      if (todayCount > 0) s.perDay[key] = todayCount - 1;
    });
    await _persist();
  }

  Future<void> _flag() async {
    final controller = TextEditingController();
    final label = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: const Color(0xFF12161A),
        title: const Text(
          'What was the trick?',
          style: TextStyle(fontSize: 15, color: Colors.white),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 90,
          style: const TextStyle(fontSize: 13, color: Colors.white),
          decoration: InputDecoration(
            hintText: 'e.g. two pointers from both ends',
            hintStyle: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.35),
            ),
          ),
          onSubmitted: (v) => Navigator.of(dialog).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(controller.text),
            child: Text('Flag', style: TextStyle(color: widget.accent)),
          ),
        ],
      ),
    );

    final text = (label ?? '').trim();
    if (text.isEmpty) return;

    final s = _state;
    if (s == null) return;
    setState(() {
      s.cards.add(
        RevisionCard(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          label: text,
          stage: 0,
          due: DsaTrackerStore.today().add(
            Duration(days: RevisionCard.intervals[0]),
          ),
        ),
      );
    });
    await _persist();
  }

  Future<void> _resolve(RevisionCard card, {required bool gotIt}) async {
    final s = _state;
    if (s == null) return;
    final i = s.cards.indexWhere((c) => c.id == card.id);
    if (i < 0) return;

    final next = gotIt ? card.advanced() : card.reset();
    setState(() {
      if (next.retired) {
        s.cards.removeAt(i);
      } else {
        s.cards[i] = next;
      }
    });
    await _persist();
  }

  // ── the arithmetic ─────────────────────────────────────────────────────

  int get _remaining {
    final s = _state;
    if (s == null) return widget.sheetSize;
    final left = widget.sheetSize - s.solved;
    return left < 0 ? 0 : left;
  }

  /// Questions a day to project with, and whether it is observed or assumed.
  (double, bool) get _rate {
    final observed = _state?.pace ?? 0;
    if (observed > 0.05) return (observed, true);
    return (widget.dailyTarget.toDouble().clamp(0.1, 100), false);
  }

  String get _forecast {
    if (_remaining == 0) return 'Sheet finished.';
    final (rate, observed) = _rate;
    final days = (_remaining / rate).ceil();
    final months = days / 30.44;
    final where = observed ? 'at your pace' : 'at your target';
    final span = months >= 1.5
        ? '${months.toStringAsFixed(1)} months'
        : '$days days';
    return '$span left $where';
  }

  /// Hours of work still in front of you, revision included.
  int get _hoursLeft {
    final raw = _remaining * widget.minutesPerQuestion / 60.0;
    // The plan's own allowance: revision costs about a quarter again.
    return (raw * 1.25).round();
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (s == null) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              valueColor: AlwaysStoppedAnimation(widget.accent),
              backgroundColor: Colors.white.withValues(alpha: 0.12),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: widget.height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(s),
          const SizedBox(height: 10),
          _progress(s),
          const SizedBox(height: 12),
          _chips(s),
          const Spacer(),
          _actions(),
          const SizedBox(height: 8),
          Text(
            '$_forecast  ·  ~$_hoursLeft h of work',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(DsaState s) {
    final streak = s.streak;
    return Row(
      children: [
        Text(
          'DSA',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.6,
            color: Colors.white.withValues(alpha: 0.55),
          ),
        ),
        const Spacer(),
        Icon(
          Icons.local_fire_department,
          size: 15,
          color: streak > 0
              ? widget.accent
              : Colors.white.withValues(alpha: 0.25),
        ),
        const SizedBox(width: 4),
        Text(
          '$streak',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: streak > 0
                ? Colors.white
                : Colors.white.withValues(alpha: 0.35),
          ),
        ),
      ],
    );
  }

  Widget _progress(DsaState s) {
    final fraction = widget.sheetSize == 0
        ? 0.0
        : (s.solved / widget.sheetSize).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '${s.solved}',
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                height: 1,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '/ ${widget.sheetSize}',
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.45),
              ),
            ),
            const Spacer(),
            Text(
              '${(fraction * 100).toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: widget.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 5,
            backgroundColor: Colors.white.withValues(alpha: 0.12),
            valueColor: AlwaysStoppedAnimation(widget.accent),
          ),
        ),
      ],
    );
  }

  Widget _chips(DsaState s) {
    final todayDone = s.doneOn(DsaTrackerStore.today());
    final due = s.due.length;
    return Row(
      children: [
        Expanded(
          child: _chip(
            label: 'TODAY',
            value: '$todayDone / ${widget.dailyTarget}',
            done: todayDone >= widget.dailyTarget,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTap: due == 0 ? null : _openDue,
            behavior: HitTestBehavior.opaque,
            child: _chip(
              label: 'REVISIT',
              value: due == 0 ? 'none' : '$due due',
              done: due == 0,
              highlight: due > 0,
            ),
          ),
        ),
      ],
    );
  }

  Widget _chip({
    required String label,
    required String value,
    bool done = false,
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlight
              ? widget.accent.withValues(alpha: 0.5)
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
              color: Colors.white.withValues(alpha: 0.4),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: done
                  ? const Color(0xFF2E9E5B)
                  : (highlight ? widget.accent : Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions() {
    return Row(
      children: [
        Expanded(
          child: _button(
            icon: Icons.add,
            label: 'Solved',
            filled: true,
            onTap: _solvedOne,
            onLongPress: _undoOne,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _button(
            icon: Icons.flag_outlined,
            label: 'Had to look',
            filled: false,
            onTap: _flag,
          ),
        ),
      ],
    );
  }

  Widget _button({
    required IconData icon,
    required String label,
    required bool filled,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: filled
              ? widget.accent
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: filled
                  ? Colors.black.withValues(alpha: 0.8)
                  : Colors.white,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: filled
                    ? Colors.black.withValues(alpha: 0.8)
                    : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openDue() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF12161A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheet) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final due = _state?.due ?? const <RevisionCard>[];
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Text(
                          'DUE TODAY',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.4,
                            color: Colors.white.withValues(alpha: 0.5),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${due.length}',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (due.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'Nothing due. Come back tomorrow.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: due.length,
                      itemBuilder: (context, i) {
                        final card = due[i];
                        return ListTile(
                          title: Text(
                            card.label,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white,
                            ),
                          ),
                          subtitle: Text(
                            'round ${card.stage + 1}'
                            ' of ${RevisionCard.intervals.length}',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white.withValues(alpha: 0.4),
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Still stuck',
                                icon: const Icon(
                                  Icons.replay,
                                  size: 19,
                                  color: Color(0xFFE05252),
                                ),
                                onPressed: () async {
                                  await _resolve(card, gotIt: false);
                                  setSheetState(() {});
                                },
                              ),
                              IconButton(
                                tooltip: 'Got it',
                                icon: Icon(
                                  Icons.check_circle,
                                  size: 19,
                                  color: widget.accent,
                                ),
                                onPressed: () async {
                                  await _resolve(card, gotIt: true);
                                  setSheetState(() {});
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
