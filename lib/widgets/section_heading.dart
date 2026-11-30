import 'package:flutter/material.dart';

/// A section's name, with a count or a summary at the end of the line.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key, this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(text, style: theme.textTheme.titleSmall),
            ),
          ),
          if (trailing case final trailing?)
            Text(trailing, style: mutedText(theme)),
        ],
      ),
    );
  }
}

/// Small secondary text: a row's details, a count.
TextStyle? mutedText(ThemeData theme) => theme.textTheme.bodyMedium?.copyWith(
  fontSize: 13,
  height: 18 / 13,
  color: theme.colorScheme.onSurfaceVariant,
  fontFeatures: const [FontFeature.tabularFigures()],
);
