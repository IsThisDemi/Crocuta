import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/chrome.dart';
import 'liquid.dart';
import 'sub_page.dart';

/// The header of pages that don't have a large title, like
/// equalizer and lyrics.
///
/// No longer a glass bar as wide as the window: the same scheme
/// as the other large-title pages once scrolled — the round back
/// button on the left, the small title in the center, the controls in a
/// capsule on the right. An edge-to-edge bar was the only element of the
/// app that didn't follow the content column, and on a wide Mac it
/// became a 1360 px strip above a 600 px page.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;

  /// Actions to the right of the title.
  final List<Widget> actions;

  /// By default it goes back; it can be overridden.
  final VoidCallback? onBack;

  const AppTopBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.onBack,
  });

  static const double _barHeight = topBarHeight;

  @override
  Size get preferredSize => const Size.fromHeight(_barHeight + AppSpacing.sm);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.xs + topWindowInset(context),
          AppSpacing.gutter,
          0,
        ),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              GlassCircleIconButton(
                icon: Icons.arrow_back_ios_new_rounded,
                tooltip: 'Back',
                onPressed: onBack ?? () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: context.texts.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              // On the other side something as wide as the back
              // button even with no controls, so the title stays at the
              // center of the window and not of the leftover space.
              if (actions.isEmpty)
                const SizedBox(width: 44)
              else
                GlassActions(actions: actions),
            ],
          ),
        ),
      ),
    );
  }
}
