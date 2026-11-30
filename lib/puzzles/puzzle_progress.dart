/// The user's puzzle record: the rating, each puzzle's first result, the
/// repeat schedule of the puzzles from their games, every attempt and the
/// theme filter. Pure Dart; saved as one JSON file.
library;

import 'dart:math' as math;

import 'puzzle.dart';
import 'puzzle_themes.dart';

/// Where a new player's rating starts.
const int startingRating = 1500;

/// Rated attempts before the rating counts as settled.
const int settlingAttempts = 20;

/// Days until a puzzle from the user's games comes back, by box (1 to 4).
const List<int> boxDays = [1, 3, 7, 21];

/// The Elo change for a result [score] (1 solved, 0.5 with a hint, 0
/// failed) against a puzzle rated [puzzleRating]. K is 40 while the rating
/// settles, then 20.
double ratingChange({
  required double rating,
  required int puzzleRating,
  required double score,
  required int ratedSoFar,
}) {
  final expected = 1 / (1 + math.pow(10, (puzzleRating - rating) / 400));
  final k = ratedSoFar < settlingAttempts ? 40 : 20;
  return k * (score - expected);
}

/// One finished attempt, as the rating screen's Recent list shows it.
class PuzzleAttempt {
  const PuzzleAttempt({
    required this.puzzleId,
    required this.solved,
    required this.at,
    required this.themes,
    this.puzzleRating,
    this.ratingChange,
    this.opponent,
  });

  final String puzzleId;
  final bool solved;
  final DateTime at;
  final List<String> themes;
  final int? puzzleRating;

  /// Null when the attempt was not rated.
  final int? ratingChange;

  /// The opponent's name, for a puzzle from the user's games.
  final String? opponent;

  Map<String, Object?> toJson() => {
    'id': puzzleId,
    'solved': solved,
    'at': at.toUtc().toIso8601String(),
    'themes': themes,
    if (puzzleRating != null) 'rating': puzzleRating,
    if (ratingChange != null) 'change': ratingChange,
    if (opponent != null) 'opponent': opponent,
  };

  static PuzzleAttempt? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final at = DateTime.tryParse('${json['at']}');
    if (id is! String || at == null) return null;
    final themes = json['themes'];
    return PuzzleAttempt(
      puzzleId: id,
      solved: json['solved'] == true,
      at: at,
      themes: themes is List ? [for (final t in themes) '$t'] : const [],
      puzzleRating: json['rating'] is int ? json['rating'] as int : null,
      ratingChange: json['change'] is int ? json['change'] as int : null,
      opponent: json['opponent'] is String ? json['opponent'] as String : null,
    );
  }
}

/// How far back the rating chart goes.
const int chartDays = 30;

/// The rating before a day's first rated puzzle and after its last.
typedef RatingDay = ({int start, int end});

/// [at]'s calendar day for the user, as UTC midnight: every day there has 24
/// hours.
DateTime _dayOf(DateTime at) {
  final local = at.toLocal();
  return DateTime.utc(local.year, local.month, local.day);
}

DateTime _daysBefore(DateTime day, int days) =>
    day.subtract(Duration(days: days));

/// A puzzle from the user's games on its repeat schedule.
class ReviewCard {
  const ReviewCard({required this.box, required this.due, bool? solved})
    : solved = solved ?? box > 1;

  /// 1 to 4; 5 is retired.
  final int box;
  final DateTime due;

  /// How the last attempt that counted ended (not practice).
  final bool solved;

  bool get retired => box > boxDays.length;

  bool isDue(DateTime now) => !retired && !due.isAfter(now);

  Map<String, Object?> toJson() => {
    'box': box,
    'due': due.toUtc().toIso8601String(),
    'solved': solved,
  };

  static ReviewCard? fromJson(Object? json) {
    if (json is! Map) return null;
    final box = json['box'];
    final due = DateTime.tryParse('${json['due']}');
    if (box is! int || due == null) return null;
    final solved = json['solved'];
    return ReviewCard(
      box: box,
      due: due,
      solved: solved is bool ? solved : null,
    );
  }
}

/// What finishing a puzzle did to the rating.
class AttemptOutcome {
  const AttemptOutcome({this.before, this.after});

  /// Both null when the attempt was not rated.
  final int? before;
  final int? after;

  bool get rated => before != null;
  int get change => (after ?? 0) - (before ?? 0);
}

class PuzzleProgress {
  PuzzleProgress({
    this.rating = startingRating * 1.0,
    this.ratedCount = 0,
    this.solvedCount = 0,
    this.failedCount = 0,
    Map<String, bool>? results,
    Map<String, ReviewCard>? cards,
    List<PuzzleAttempt>? recent,
    Set<String>? selectedThemes,
    Map<DateTime, RatingDay>? ratingDays,
  }) : ratingDays = ratingDays ?? {},
       results = results ?? {},
       cards = cards ?? {},
       recent = recent ?? [],
       selectedThemes = selectedThemes ?? {};

  double rating;
  int ratedCount;
  int solvedCount;
  int failedCount;

  /// Each attempted puzzle's FIRST result: true when solved.
  final Map<String, bool> results;

  /// The repeat schedule of the puzzles from the user's games.
  final Map<String, ReviewCard> cards;

  /// Every attempt, newest first.
  final List<PuzzleAttempt> recent;

  /// Each day with a rated puzzle, by [_dayOf].
  final Map<DateTime, RatingDay> ratingDays;

  /// The rated puzzles' filter.
  final Set<String> selectedThemes;

  int get shownRating => rating.round();

  /// The rating at the end of each of the last [days] days, oldest first,
  /// after the rating before the first of them; a day without a rated puzzle
  /// keeps the rating it had. Starts at the first day played when that is
  /// later. Just the rating when none was played in that time.
  List<int> ratingHistory(DateTime now, {int days = chartDays}) {
    final today = _dayOf(now);
    final since = _daysBefore(today, days - 1);
    final first = _firstSince(since);
    if (first == null) return [shownRating];
    // Played before this span too: the line starts at its edge.
    final playedBefore = ratingDays.keys.any((day) => day.isBefore(since));
    var day = playedBefore ? since : first;
    var rating = ratingDays[first]!.start;
    final ratings = [rating];
    while (!day.isAfter(today)) {
      rating = ratingDays[day]?.end ?? rating;
      ratings.add(rating);
      day = _daysBefore(day, -1);
    }
    return ratings;
  }

  /// The rating change over the last 7 days, today included.
  int weekChange(DateTime now) {
    final first = _firstSince(_daysBefore(_dayOf(now), 6));
    return first == null ? 0 : shownRating - ratingDays[first]!.start;
  }

  DateTime? _firstSince(DateTime since) {
    DateTime? first;
    for (final day in ratingDays.keys) {
      if (day.isBefore(since)) continue;
      if (first == null || day.isBefore(first)) first = day;
    }
    return first;
  }

  void _noteRating(DateTime at, {required int before, required int after}) {
    final day = _dayOf(at);
    ratingDays[day] = (start: ratingDays[day]?.start ?? before, end: after);
  }

  /// Moves [from]'s result and schedule to [to], a copy of the same puzzle,
  /// unless [to] was attempted itself.
  void takeOver({required String from, required String to}) {
    final result = results.remove(from);
    final card = cards.remove(from);
    if (attempted(to)) return;
    if (result != null) results[to] = result;
    if (card != null) cards[to] = card;
  }

  bool attempted(String id) => results.containsKey(id);

  /// Records a finished attempt. The first attempt of a bundled puzzle moves
  /// the rating; a later one, or [practice], does not. A puzzle from the
  /// user's games moves along its repeat schedule instead (not in practice).
  AttemptOutcome record(
    Puzzle puzzle, {
    required bool solved,
    required bool hinted,
    required bool practice,
    required DateTime now,
  }) {
    final first = !attempted(puzzle.id);
    if (first) results[puzzle.id] = solved;
    int? before;
    int? after;
    final puzzleRating = puzzle.rating;
    if (first && !practice && puzzleRating != null) {
      before = shownRating;
      rating += ratingChange(
        rating: rating,
        puzzleRating: puzzleRating,
        score: solved ? (hinted ? 0.5 : 1) : 0,
        ratedSoFar: ratedCount,
      );
      ratedCount++;
      if (solved) {
        solvedCount++;
      } else {
        failedCount++;
      }
      after = shownRating;
      _noteRating(now, before: before, after: after);
    }
    // A solve moves the box up only on schedule: a repeat served early
    // would otherwise retire a puzzle in minutes. A failure always sends it
    // back to box 1.
    final card = cards[puzzle.id];
    final onSchedule = card == null || card.isDue(now);
    if (puzzle.isFromMyGames && !practice) {
      if (onSchedule || !solved) {
        final box = card?.box ?? 1;
        final next = !solved ? 1 : (hinted ? box : box + 1);
        cards[puzzle.id] = ReviewCard(
          box: next,
          due: now.add(Duration(days: boxDays[math.min(next, 4) - 1])),
          solved: solved,
        );
      } else {
        cards[puzzle.id] = ReviewCard(
          box: card.box,
          due: card.due,
          solved: true,
        );
      }
    }
    final origin = puzzle.origin;
    recent.insert(
      0,
      PuzzleAttempt(
        puzzleId: puzzle.id,
        solved: solved,
        at: now,
        themes: puzzle.themes,
        puzzleRating: puzzleRating,
        ratingChange: before == null ? null : after! - before,
        opponent: origin?.opponent,
      ),
    );
    return AttemptOutcome(before: before, after: after);
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'rating': rating,
    'rated': ratedCount,
    'solved': solvedCount,
    'failed': failedCount,
    'results': results,
    'cards': {for (final e in cards.entries) e.key: e.value.toJson()},
    'recent': [for (final a in recent) a.toJson()],
    'days': {
      for (final e in ratingDays.entries)
        e.key.toIso8601String(): [e.value.start, e.value.end],
    },
    'selected': selectedThemes.toList(),
  };

  /// Reads [json]; anything unreadable starts fresh.
  factory PuzzleProgress.fromJson(Object? json) {
    if (json is! Map || json['version'] != 1) return PuzzleProgress();
    int intOf(Object? v) => v is int ? v : 0;
    final results = json['results'];
    final cards = json['cards'];
    final recent = json['recent'];
    final selected = json['selected'];
    final rating = json['rating'];
    final days = json['days'];
    final progress = PuzzleProgress(
      rating: rating is num ? rating.toDouble() : startingRating * 1.0,
      ratedCount: intOf(json['rated']),
      solvedCount: intOf(json['solved']),
      failedCount: intOf(json['failed']),
      results: results is Map
          ? {
              for (final e in results.entries)
                if (e.value is bool) '${e.key}': e.value as bool,
            }
          : null,
      cards: cards is Map
          ? {
              for (final e in cards.entries)
                '${e.key}': ?ReviewCard.fromJson(e.value),
            }
          : null,
      recent: recent is List
          ? [for (final a in recent) ?PuzzleAttempt.fromJson(a)]
          : null,
      // A tag the app no longer shows is dropped.
      selectedThemes: selected is List
          ? {
              for (final t in selected)
                if (themeOf('$t') != null) '$t',
            }
          : null,
      ratingDays: days is Map
          ? {
              for (final e in days.entries)
                if (DateTime.tryParse('${e.key}') case final day?)
                  if (e.value case [final int start, final int end])
                    day: (start: start, end: end),
            }
          : null,
    );
    if (days is! Map) progress._daysFromRecent();
    return progress;
  }

  /// A record from before the days were kept: walked back from the rating
  /// through the kept attempts.
  void _daysFromRecent() {
    var after = shownRating;
    for (final attempt in recent) {
      final change = attempt.ratingChange;
      if (change == null) continue;
      final day = _dayOf(attempt.at);
      ratingDays[day] = (
        start: after - change,
        end: ratingDays[day]?.end ?? after,
      );
      after -= change;
    }
  }
}
