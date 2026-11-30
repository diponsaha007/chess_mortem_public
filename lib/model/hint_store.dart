import 'package:shared_preferences/shared_preferences.dart';

/// Remembers which one-time cards the user has answered. A class so tests
/// can substitute one.
class HintStore {
  const HintStore();

  static const _nameHintKey = 'name_hint_dismissed';
  static const _reviewCardKey = 'review_card_answered';

  /// True when the "set your name" card should stay hidden.
  Future<bool> isNameHintDismissed() => _isSet(_nameHintKey);

  Future<void> dismissNameHint() => _set(_nameHintKey);

  /// True when the "leave a review" card should stay hidden: it was
  /// dismissed, or the listing was opened from it.
  Future<bool> isReviewCardAnswered() => _isSet(_reviewCardKey);

  Future<void> answerReviewCard() => _set(_reviewCardKey);

  /// Unreadable storage reads as set: a card that cannot be dismissed for
  /// good is a nag.
  Future<bool> _isSet(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) ?? false;
    } catch (_) {
      return true;
    }
  }

  Future<void> _set(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, true);
    } catch (_) {} // it comes back next start, nothing worse
  }
}
