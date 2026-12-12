import 'package:flutter/material.dart';

/// Cards and panels.
const double cardRadius = 12;

/// Buttons.
const double buttonRadius = 10;

/// The height of a screen's or a card's main buttons (Solve, Analyze, Next,
/// Use puzzles, Find my games), so they read as one kind of button.
const double mainButtonHeight = 48;

/// The text of those buttons.
TextStyle? mainButtonText(ThemeData theme) =>
    theme.textTheme.titleMedium?.copyWith(letterSpacing: 0);

/// The line around cards and between their rows.
BorderSide hairline(ColorScheme scheme) =>
    BorderSide(color: scheme.onSurface.withValues(alpha: 0.1));

/// A card's rounded outline.
RoundedRectangleBorder cardShape(ColorScheme scheme) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(cardRadius),
  side: hairline(scheme),
);

/// The whole app's look.
ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Colors.teal,
    brightness: Brightness.dark,
  );
  final button = ButtonStyle(
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(buttonRadius)),
    ),
  );
  return ThemeData(
    colorScheme: scheme,
    textTheme: const TextTheme(
      titleLarge: TextStyle(fontWeight: FontWeight.w500),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(style: button),
    segmentedButtonTheme: SegmentedButtonThemeData(style: button),
    cardTheme: CardThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
      ),
    ),
  );
}
