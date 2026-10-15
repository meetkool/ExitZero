import 'dart:convert';
import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';

/// One thing you had to look up, waiting to come back around.
///
/// The label is your own sentence about what the trick was. That is the
/// whole point: a saved solution you cannot explain is not revision, and a
/// list of problem names belongs to whoever curated it, not to you.
class RevisionCard {
  final String id;
  final String label;

  /// 0, 1, 2 -> due in 3, 7, 21 days. Past the last one it retires.
  final int stage;
  final DateTime due;

  const RevisionCard({
    required this.id,
    required this.label,
    required this.stage,
    required this.due,
  });

  /// The spacing from the plan: see it again at 3, 7 and 21 days.
  static const List<int> intervals = [3, 7, 21];

  bool get isDue => !due.isAfter(DsaTrackerStore.today());

  RevisionCard advanced() {
    final next = stage + 1;
    return RevisionCard(
      id: id,
      label: label,
      stage: next,
      due: DsaTrackerStore.today().add(
        Duration(days: intervals[min(next, intervals.length - 1)]),
      ),
    );
  }

  /// Still stuck: back to the start rather than pushed further away.
  RevisionCard reset() {
    return RevisionCard(
      id: id,
      label: label,
      stage: 0,
      due: DsaTrackerStore.today().add(Duration(days: intervals[0])),
    );
  }

  bool get retired => stage >= intervals.length;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'stage': stage,
    'due': due.toIso8601String(),
  };

  static RevisionCard? fromJson(dynamic v) {
    if (v is! Map) return null;
    final due = DateTime.tryParse((v['due'] ?? '').toString());
    if (due == null) return null;
    return RevisionCard(
      id: (v['id'] ?? '').toString(),
      label: (v['label'] ?? '').toString(),
      stage: (v['stage'] as num?)?.toInt() ?? 0,
      due: due,
    );
  }
}

/// Everything the tracker remembers.
class DsaState {
  int solved;

  /// 'yyyy-mm-dd' -> how many you got through that day. This is what makes
  /// the finish date an observation rather than a wish.
  Map<String, int> perDay;

  List<RevisionCard> cards;

  DsaState({
    this.solved = 0,
    Map<String, int>? perDay,
    List<RevisionCard>? cards,
  })  : perDay = perDay ?? <String, int>{},
        cards = cards ?? <RevisionCard>[];

  Map<String, dynamic> toJson() => {
    'solved': solved,
    'perDay': perDay,
    'cards': cards.map((c) => c.toJson()).toList(),
  };

  static DsaState fromJson(dynamic v) {
    if (v is! Map) return DsaState();
    final perDay = <String, int>{};
    final raw = v['perDay'];
    if (raw is Map) {
      raw.forEach((k, val) {
        final n = (val as num?)?.toInt();
        if (n != null) perDay[k.toString()] = n;
      });
    }
    final cards = <RevisionCard>[];
    final rawCards = v['cards'];
    if (rawCards is List) {
      for (final c in rawCards) {
        final card = RevisionCard.fromJson(c);
        if (card != null && !card.retired) cards.add(card);
      }
    }
    return DsaState(
      solved: (v['solved'] as num?)?.toInt() ?? 0,
      perDay: perDay,
      cards: cards,
    );
  }

  // ── what the numbers actually say ──────────────────────────────────────

  List<RevisionCard> get due {
    final list = cards.where((c) => c.isDue).toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    return list;
  }

  int doneOn(DateTime day) => perDay[DsaTrackerStore.key(day)] ?? 0;

  /// Consecutive days up to today with at least one question.
  ///
  /// Today not being started yet does not break it -- the streak is only
  /// lost once a whole day has gone by empty.
  int get streak {
    var day = DsaTrackerStore.today();
    if (doneOn(day) == 0) {
      day = day.subtract(const Duration(days: 1));
    }
    var count = 0;
    while (doneOn(day) > 0) {
      count++;
      day = day.subtract(const Duration(days: 1));
      // A tracker should not walk back through years of empty keys.
      if (count > 3650) break;
    }
    return count;
  }

  /// Questions a day, averaged over the last fortnight.
  ///
  /// Over the whole fortnight, not over the days you showed up: the days
  /// you skipped are exactly what makes a finish date honest.
  double get pace {
    var total = 0;
    final start = DsaTrackerStore.today().subtract(const Duration(days: 13));
    for (var i = 0; i < 14; i++) {
      total += doneOn(start.add(Duration(days: i)));
    }
    return total / 14.0;
  }
}

/// Stores the tracker's state on the device.
class DsaTrackerStore {
  DsaTrackerStore._();

  static const String _key = 'dsa_tracker_state';

  static DateTime today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  static String key(DateTime day) {
    final m = day.month.toString().padLeft(2, '0');
    final d = day.day.toString().padLeft(2, '0');
    return '${day.year}-$m-$d';
  }

  static Future<DsaState> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return DsaState();
      return DsaState.fromJson(jsonDecode(raw));
    } catch (_) {
      return DsaState();
    }
  }

  static Future<void> save(DsaState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(state.toJson()));
    } catch (_) {
      // Losing a tick is not worth interrupting anything over.
    }
  }
}
