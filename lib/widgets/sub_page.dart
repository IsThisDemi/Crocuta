import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../widgets/content_width.dart';
import 'app_background.dart';
import 'detail_scaffold.dart';
import 'large_title.dart';
import 'liquid.dart';
import 'native_glass.dart';

/// Chrome for a screen pushed inside a tab's navigator.
///
/// The same scheme as the other pages: the round glass back button at
/// top left, the large title at the top of the content, and when scrolling the
/// small title that appears in the button's row. Before, these pages
/// had a glass bar as wide as the whole window — on a Mac 1360 px
/// for a 1100 content column — while Home, Library, Stats and
/// the album and artist pages already had the large title: two ways of
/// saying "where you are" in the same app.
///
/// The large title must scroll away along with the content, but the content
/// is each page's own (a list, a grid, a column with a
/// list inside, an empty state). Instead of asking each one to put
/// the title at its head, here there's a [NestedScrollView]: the title sits
/// in the scrolling header, and the page's list continues from there.
///
/// Nothing here draws a mini player or a tab bar: those live once, in the
/// shell, and stay put while routes come and go.
class SubPage extends StatelessWidget {
  final Widget child;

  /// The large title. Without it, the page starts below the back button.
  final String? title;

  /// Controls at the top right, opposite the back button, inside a
  /// glass capsule.
  final List<Widget> actions;

  /// The column's width, which is also the title's: a page
  /// as narrow as settings must have the title aligned to its
  /// rows, not to the edge of a wider column that can't be seen.
  final double maxWidth;

  const SubPage({
    super.key,
    required this.child,
    this.title,
    this.actions = const [],
    this.maxWidth = ContentWidth.wide,
  });

  @override
  Widget build(BuildContext context) {
    final buttonTop =
        MediaQuery.paddingOf(context).top +
        DetailScaffold.backButtonOffset +
        topWindowInset(context);
    final hasTitle = title != null && title!.isNotEmpty;

    // The margin for the window's traffic lights is already put by this page,
    // in the header: the child must not add it again, or screens that
    // are also tab roots — the queue — would count it twice.
    final content = TopInsetApplied(child: WindowInsetApplied(child: child));

    final Widget body;
    if (!hasTitle) {
      body = ContentWidth(
        maxWidth: maxWidth,
        child: Padding(
          padding: EdgeInsets.only(top: topBarInset(context)),
          child: content,
        ),
      );
    } else {
      body = CollapsingTitleFrame(
        title: title!,
        barOffset: DetailScaffold.backButtonOffset,
        child: ContentWidth(
          maxWidth: maxWidth,
          child: NestedScrollView(
            headerSliverBuilder: (context, _) => [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.gutter,
                    topBarInset(context) - AppSpacing.md,
                    AppSpacing.gutter,
                    AppSpacing.xs,
                  ),
                  child: LargeTitle(title!, maxLines: 2),
                ),
              ),
            ],
            // The page's list must take the controller that the
            // NestedScrollView hands it, otherwise title and list scroll
            // each on its own. It takes it by itself only on iOS and
            // Android: on the Mac Flutter doesn't make the primary
            // controller inherited, and it's requested here for all platforms.
            body: Builder(
              builder: (context) => PrimaryScrollController(
                controller: PrimaryScrollController.of(context),
                automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
                child: content,
              ),
            ),
          ),
        ),
      );
    }

    return GlassScaffold(
      background: const AppBackground(),
      statusBarStyle: GlassStatusBarStyle.light,
      topEdgeFade: hasStatusBarFade,
      topEdgeFadeExtent: statusBarOnlyFade,
      bodyOverlays: [
        Positioned(
          left: AppSpacing.gutter,
          top: buttonTop,
          child: GlassCircleIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        if (actions.isNotEmpty)
          Positioned(
            right: AppSpacing.gutter,
            top: buttonTop,
            child: GlassActions(actions: actions),
          ),
      ],
      body: Material(type: MaterialType.transparency, child: body),
    );
  }
}

/// A page's controls inside a glass capsule, as tall as the
/// back button facing it.
///
/// A capsule and not a circle per control: these pages' controls
/// have different shapes (an icon, a text, a switch), and the
/// common container makes them read as a single group, like the capsule
/// of controls at the top right of iOS 26.
class GlassActions extends StatelessWidget {
  final List<Widget> actions;

  const GlassActions({super.key, required this.actions});

  static const double _height = 44;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      child: Stack(
        children: [
          Positioned.fill(
            child: NativeGlass(
              capsule: true,
              radius: _height / 2,
              opacity: 0.72,
              fallback: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.ink700.withValues(alpha: 0.78),
                  borderRadius: AppRadius.br(AppRadius.pill),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          ),
        ],
      ),
    );
  }
}
