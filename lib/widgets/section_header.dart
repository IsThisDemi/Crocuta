import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// A section heading with an optional trailing action.
///
/// Replaces four near-identical private `_SectionTitle` / `_SectionHeader`
/// classes that had drifted apart in home_content, stats, search and the
/// old liquid.dart.
class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Trailing widget used when [actionLabel] is not enough.
  final Widget? trailing;

  /// Where the title leads, when the section has a full version.
  ///
  /// With this the title becomes tappable and an arrow appears next to it,
  /// as in Apple Music: it's the lightest affordance one can add, and it
  /// takes the space of one character instead of a "See All" button
  /// hanging on the right.
  final VoidCallback? onTitleTap;

  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.trailing,
    this.onTitleTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.gutter,
        AppSpacing.xl,
        AppSpacing.gutter,
        AppSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (onTitleTap != null)
                  _TappableTitle(title: title, onTap: onTitleTap!)
                else
                  // On one line: if it doesn't fit it shrinks a little, instead
                  // of wrapping or losing the end ("New from artists
                  // you fo...").
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: sectionTitleStyle(context),
                    ),
                  ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: context.texts.bodySmall),
                  ),
              ],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

/// The title with the arrow, tappable as a whole.
class _TappableTitle extends StatelessWidget {
  final String title;
  final VoidCallback onTap;

  const _TappableTitle({required this.title, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        // The target includes the arrow and the space between the two, not
        // just the text: a twelve-pixel arrow on its own would be hard to
        // hit with a finger.
        behavior: HitTestBehavior.opaque,
        // On one line, arrow included: if it doesn't fit it shrinks a little
        // instead of losing the end of the title.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, maxLines: 1, style: sectionTitleStyle(context)),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.arrow_forward_rounded,
                size: 20,
                color: context.colors.accentMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A section's title: tight and heavy like the page title, at half size.
/// The structure of the page must be readable across the sections, not a
/// row of labels all identical to the row text.
TextStyle? sectionTitleStyle(BuildContext context) =>
    context.texts.headlineMedium?.copyWith(fontSize: 30, height: 1.05);
