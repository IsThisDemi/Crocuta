import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../models/artist.dart';
import '../models/explore.dart';
import '../navigation.dart';
import '../providers.dart';
import '../widgets/empty_state.dart';
import '../widgets/media_card.dart';
import '../widgets/section_header.dart';
import '../widgets/sub_page.dart';
import '../widgets/spot_layouts.dart';
import '../design/spot.dart';

/// A category: a cluster of blob covers, taken from its
/// playlists, with the name below in large type.
///
/// For categories YouTube Music gives only a name and a color, no image:
/// the covers are those of the category's first playlists, from the
/// same request that's needed anyway to open it, made earlier. YouTube's
/// color no longer fills the tile — Macchia is black, and only the accent
/// has full color — but it stays as a glow behind the cluster:
/// enough to tell Chill from Workout at a glance.
class CategoryTile extends ConsumerWidget {
  final BrowseCategory category;

  const CategoryTile({super.key, required this.category});

  /// The minimum contrast of the white behind the name: the threshold for
  /// large bold text.
  static const minContrast = 3.2;

  /// How much the scrim behind the name darkens, at the bottom left.
  ///
  /// It's the weakest value the scrim has where the text sits — at
  /// most it's darker — and the contrast is measured on that.
  static const scrimUnderTitle = 0.22;

  /// The black scrim as the text sees it, to composite over a color.
  static const _scrim = Color.fromRGBO(0, 0, 0, scrimUnderTitle);

  /// The tile's color as seen behind the name, scrim included.
  static Color underTitle(Color tone) => Color.alphaBlend(_scrim, tone);

  /// YouTube's color made vivid, like Apple Music's tiles:
  /// (top left, bottom right).
  ///
  /// Before, the whole tile was darkened until white reached
  /// 3.2:1, and yellows and oranges ("Commute", "Energize") became
  /// olive green and mustard: a saturated yellow is very light, and darkened stays
  /// a dull yellow, it doesn't become a dark yellow. Now:
  ///
  /// - yellows turn toward orange, which darkened stays warm and bright;
  /// - saturation goes up, because YouTube's colors are often
  ///   pastel, and a darkened pastel goes toward gray;
  /// - lightness stops halfway, and goes down only as much as the text needs,
  ///   measuring the real contrast and not HSL "lightness";
  /// - the name has a light dark scrim behind it at the bottom left, which
  ///   brings the contrast where needed without dimming the whole tile;
  /// - the bottom of the gradient is the same hue deeper, turned slightly
  ///   toward red, not the same hue toward gray.
  ///
  /// Grays stay gray: raising their saturation would invent a color.
  static (Color, Color) tones(int color) {
    var hsl = HSLColor.fromColor(Color(color));
    final grey = hsl.saturation < 0.12;
    if (!grey) {
      hsl = hsl
          .withHue(_awayFromYellow(hsl.hue))
          .withSaturation(hsl.saturation.clamp(0.62, 0.88));
    }
    hsl = hsl.withLightness(hsl.lightness.clamp(0.0, 0.56));
    while (hsl.lightness > 0.05 &&
        _contrastOnWhite(underTitle(hsl.toColor())) < minContrast) {
      hsl = hsl.withLightness(hsl.lightness - 0.01);
    }
    // Warm hues go down toward red, like an ember; the others
    // stay where they are, deeper: a blue turning toward cyan or a
    // green toward yellow would get lighter instead of going down.
    final warm = !grey && hsl.hue < 45;
    final bottom = hsl
        .withHue(warm ? (hsl.hue - 8).clamp(0.0, 360.0) : hsl.hue)
        .withSaturation(grey ? hsl.saturation : 0.92)
        .withLightness((hsl.lightness - 0.14).clamp(0.05, 1.0));
    return (hsl.toColor(), bottom.toColor());
  }

  /// Yellows (between 38 and 62 degrees) toward orange, between 26 and 38;
  /// lime greens (between 62 and 125) toward full green, between 100 and 125.
  ///
  /// Yellow is the only hue that can't stand being darkened: at
  /// half lightness it's already mustard, and lime is already olive. Orange and the
  /// green next to it hold up, and in the grid they still read as
  /// "the warm" and "the cool" that YouTube meant.
  static double _awayFromYellow(double hue) {
    if (hue >= 38 && hue < 62) return 26 + (hue - 38) * 12 / 24;
    if (hue >= 62 && hue < 125) return 100 + (hue - 62) * 25 / 63;
    return hue;
  }

  static double _contrastOnWhite(Color c) =>
      1.05 / (c.computeLuminance() + 0.05);

  /// How many covers in the cluster.
  static const covers = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (tone, _) = tones(category.color);
    final shelves = ref.watch(categoryProvider(category.params)).valueOrNull;
    final urls = <String>[
      for (final (_, cards) in shelves ?? const <(String, List<AlbumCard>)>[])
        for (final c in cards)
          if (c.thumbnailUrl.isNotEmpty) c.thumbnailUrl,
    ].take(covers).toList();

    return _CategoryCluster(
      title: category.title,
      tone: tone,
      urls: urls,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => CategoryScreen(category: category)),
      ),
    );
  }
}

class _CategoryCluster extends StatefulWidget {
  final String title;
  final Color tone;
  final List<String> urls;
  final VoidCallback onTap;

  const _CategoryCluster({
    required this.title,
    required this.tone,
    required this.urls,
    required this.onTap,
  });

  @override
  State<_CategoryCluster> createState() => _CategoryClusterState();
}

class _CategoryClusterState extends State<_CategoryCluster> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final tone = widget.tone;
    // YouTube's tone is darkened to hold the white on top: for the
    // glow and for the name under the mouse it's lit up a little again.
    final lit = Color.lerp(tone, Colors.white, 0.3)!;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: LayoutBuilder(
          builder: (context, box) {
            final size = CategoryGrid.clusterFor(box.maxWidth);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: box.maxWidth,
                  height: size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // The glow: the category's color showing through
                      // from behind the covers and fading into black.
                      Positioned(
                        left: -size * 0.3,
                        top: -size * 0.3,
                        width: size * 1.6,
                        height: size * 1.6,
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: _hover ? 1 : 0.75,
                            duration: AppMotion.fast,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  colors: [
                                    lit.withValues(alpha: 0.55),
                                    lit.withValues(alpha: 0.16),
                                    Colors.transparent,
                                  ],
                                  stops: const [0, 0.45, 1],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        width: size,
                        height: size,
                        child: AnimatedScale(
                          scale: _hover ? 1.06 : 1,
                          alignment: Alignment.bottomLeft,
                          duration: AppMotion.fast,
                          curve: Curves.easeOutCubic,
                          child: widget.urls.isEmpty
                              ? _Placeholder(seed: widget.title, color: tone)
                              : SpotCluster(urls: widget.urls, size: size),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: CategoryGrid.titleGap),
                AnimatedSlide(
                  offset: Offset(_hover ? 0.03 : 0, 0),
                  duration: AppMotion.fast,
                  curve: Curves.easeOutCubic,
                  child: AnimatedDefaultTextStyle(
                    duration: AppMotion.fast,
                    style: context.texts.headlineSmall!.copyWith(
                      fontSize: CategoryGrid.titleSize,
                      height: 1.1,
                      color: _hover ? lit : context.colors.textStrong,
                    ),
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Until the covers arrive: a blob in the category's color,
/// muted, where the cluster's large one will go.
class _Placeholder extends StatelessWidget {
  final String seed;
  final Color color;

  const _Placeholder({required this.seed, required this.color});

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      widthFactor: 0.74,
      heightFactor: 0.74,
      alignment: Alignment.bottomLeft,
      child: SpotMotionBuilder(
        builder: (context, t) => DecoratedBox(
          decoration: ShapeDecoration(
            color: color.withValues(alpha: 0.5),
            shape: SpotBorder(
              seed: seed,
              wobble: 0.8,
              time: t,
              music: SpotMotion.musicOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

/// A grid of tiles that adapts to the width.
///
/// It doesn't scroll on its own: it sits inside the page's lists, which scroll.
class CategoryGrid extends StatelessWidget {
  final List<BrowseCategory> items;

  /// If given, the grid shows only full rows: as many columns as
  /// fit, for this number of rows, and the leftover categories
  /// stay in the all-categories page.
  ///
  /// On the search page eight fixed tiles over five columns
  /// left a second row with two holes: the right number depends
  /// on the width, so the grid chooses it and not whoever uses it.
  final int? rows;

  const CategoryGrid({super.key, required this.items, this.rows});

  /// How many columns fit in a width: tiles of about 200 pixels,
  /// never fewer than two — on a phone — and never more than six.
  static int columnsFor(double width) => (width / 200).floor().clamp(2, 6);

  /// The cluster's side in a tile [tile] wide.
  static double clusterFor(double tile) => (tile * 0.62).clamp(84.0, 132.0);

  static const titleGap = 10.0;
  static const titleSize = 22.0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
      child: LayoutBuilder(
        builder: (context, box) {
          final columns = columnsFor(box.maxWidth);
          const gap = AppSpacing.md;
          final tile = (box.maxWidth - gap * (columns - 1)) / columns;
          var shown = items;
          if (rows case final rows?) {
            final fit = items.length.clamp(0, columns * rows);
            // Only whole rows; if not even one fits, we show
            // what there is rather than nothing.
            shown = items
                .take(fit < columns ? fit : fit - fit % columns)
                .toList();
          }
          return GridView.builder(
            shrinkWrap: true,
            // The glow behind the clusters spills out of the tiles: cut at the
            // grid's edge it would show a straight edge.
            clipBehavior: Clip.none,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: gap,
              mainAxisSpacing: AppSpacing.lg,
              // Cluster, space, name: nothing more, the rest is black.
              mainAxisExtent: clusterFor(tile) + titleGap + titleSize * 1.1 + 4,
            ),
            itemCount: shown.length,
            itemBuilder: (_, i) => CategoryTile(category: shown[i]),
          );
        },
      ),
    );
  }
}

/// All the categories, in groups.
class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(categoriesProvider);
    return SubPage(
      title: 'Browse Categories',
      child: groups.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Could not load the categories',
        ),
        data: (groups) => ListView(
          padding: EdgeInsets.only(bottom: listBottomPadding(context, ref)),
          children: [
            for (final g in groups) ...[
              SectionHeader(title: g.title),
              CategoryGrid(items: g.items),
            ],
          ],
        ),
      ),
    );
  }
}

/// An open category: its playlists, in rows.
class CategoryScreen extends ConsumerWidget {
  final BrowseCategory category;

  const CategoryScreen({super.key, required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shelves = ref.watch(categoryProvider(category.params));
    return SubPage(
      title: category.title,
      child: shelves.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Could not load this category',
        ),
        data: (shelves) => shelves.isEmpty
            ? const EmptyState(
                icon: Icons.queue_music_rounded,
                title: 'Nothing here',
              )
            : ListView(
                padding: EdgeInsets.only(
                  bottom: listBottomPadding(context, ref),
                ),
                children: [
                  for (final (title, cards) in shelves) ...[
                    SectionHeader(title: title),
                    MediaCardRail(
                      itemCount: cards.length,
                      itemBuilder: (_, i) => MediaCard(
                        imageUrl: cards[i].thumbnailUrl,
                        title: cards[i].title,
                        subtitle: cards[i].subtitle,
                        onTap: () => openPlaylist(
                          context,
                          cards[i].browseId,
                          cards[i].title,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
