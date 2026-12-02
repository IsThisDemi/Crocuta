import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import 'content_width.dart';
import 'thumbnail.dart';

/// An entry of the spread: cover, caption, what the tap does.
class CoatItem {
  final String imageUrl;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const CoatItem({
    required this.imageUrl,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.onLongPress,
  });
}

/// Covers laid out like the spots of a coat.
///
/// Two rows offset by half a column, with blobs of different sizes: the
/// second row fits into the gaps of the first instead of sitting under it
/// in rows and columns. It is the section that says "Blob" as soon as Home
/// opens, so the layout is fixed (the sizes follow a rhythm, not
/// chance) and only the column width changes.
///
/// If full-size columns don't fit — the phone — the spread
/// scrolls sideways instead of shrinking.
class SpotCoat extends StatelessWidget {
  final List<CoatItem> items;

  /// The width of a column below which the spread stops
  /// shrinking and starts scrolling.
  final double minColumn;

  /// The one beyond which it no longer widens: on a big monitor nine
  /// covers three hundred pixels wide become a wall.
  final double maxColumn;

  const SpotCoat({
    super.key,
    required this.items,
    this.minColumn = 138,
    this.maxColumn = 230,
  });

  /// The rhythm of the sizes: big, small, medium... never two equal ones adjacent.
  static const _sizes = [1.0, 0.74, 0.9, 0.68, 0.96, 0.8, 0.7, 0.92, 0.78];

  /// How far each blob drops from the top of its row, as a fraction of the
  /// column: the small ones sit lower, so the captions don't
  /// form a straight line.
  static const _drop = [0.0, 0.16, 0.04, 0.2, 0.0, 0.1, 0.18, 0.02, 0.12];

  static const double _caption = 50;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final top = (items.length + 1) ~/ 2;
    final bleed = AppSpacing.gutter + RailBleed.of(context);

    return LayoutBuilder(
      builder: (context, box) {
        final avail = box.maxWidth - bleed * 2;
        final fit = avail / (top + 0.5);
        final col = fit.clamp(minColumn, maxColumn).toDouble();
        final scrolls = fit < minColumn;
        final width = col * (top + 0.5);

        // First row on whole columns, second halfway between two.
        final placed = <({Offset at, double size, CoatItem item})>[];
        var rowOneBottom = 0.0;
        for (var i = 0; i < items.length; i++) {
          final first = i < top;
          final k = first ? i : i - top;
          final size = col * 0.88 * _sizes[i % _sizes.length];
          final cx = (first ? k + 0.5 : k + 1.0) * col;
          final dy = col * _drop[i % _drop.length];
          placed.add((
            at: Offset(cx - size / 2, dy),
            size: size,
            item: items[i],
          ));
          if (first) {
            rowOneBottom = math.max(rowOneBottom, dy + size + _caption);
          }
        }
        // The second row rises a little into the first: that is the fit.
        final rowTwoTop = rowOneBottom - col * 0.14;
        var height = rowOneBottom;
        for (var i = top; i < placed.length; i++) {
          final p = placed[i];
          placed[i] = (
            at: p.at.translate(0, rowTwoTop),
            size: p.size,
            item: p.item,
          );
          height = math.max(height, p.at.dy + rowTwoTop + p.size + _caption);
        }

        final coat = SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final p in placed)
                Positioned(
                  left: p.at.dx - (col - p.size) / 2,
                  top: p.at.dy,
                  width: col,
                  child: _CoatSpot(item: p.item, size: p.size),
                ),
            ],
          ),
        );

        final padded = Padding(
          padding: EdgeInsets.symmetric(horizontal: bleed),
          child: coat,
        );
        if (!scrolls) return Align(alignment: Alignment.topLeft, child: padded);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: padded,
        );
      },
    );
  }
}

class _CoatSpot extends StatefulWidget {
  final CoatItem item;
  final double size;

  const _CoatSpot({required this.item, required this.size});

  @override
  State<_CoatSpot> createState() => _CoatSpotState();
}

class _CoatSpotState extends State<_CoatSpot> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final scale = _down ? 0.96 : (_hover ? 1.04 : 1.0);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.onTap,
        onLongPress: item.onLongPress,
        onSecondaryTap: item.onLongPress,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: scale,
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              child: SizedBox.square(
                dimension: widget.size,
                child: SpotThumbnail(url: item.imageUrl),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            CoatCaption(title: item.title, subtitle: item.subtitle),
          ],
        ),
      ),
    );
  }
}

/// The caption under a blob: light title, line below in the muted
/// track color. Centered, because the blob has no left edge
/// to align to.
class CoatCaption extends StatelessWidget {
  final String title;
  final String? subtitle;
  final TextAlign align;

  const CoatCaption({
    super.key,
    required this.title,
    this.subtitle,
    this.align = TextAlign.center,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align == TextAlign.center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: context.texts.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (subtitle != null && subtitle!.isNotEmpty)
          Text(
            subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: align,
            style: context.texts.bodySmall?.copyWith(
              color: context.colors.accentMuted,
            ),
          ),
      ],
    );
  }
}

/// A cluster: three covers like three nearby blobs, one big and two
/// small. It is the face of a collection — a mix, a station, a
/// playlist — that has no cover of its own but is made of others.
class SpotCluster extends StatelessWidget {
  final List<String> urls;
  final double size;

  /// A mark at the center of the big blob (a mix's icon).
  final Widget? badge;

  const SpotCluster({
    super.key,
    required this.urls,
    required this.size,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final u = [...urls.where((x) => x.isNotEmpty)];
    String at(int i) => u.isEmpty ? '' : u[i % u.length];
    final big = size * 0.74;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (u.length > 1)
            Positioned(
              right: 0,
              top: 0,
              width: size * 0.42,
              height: size * 0.42,
              child: SpotThumbnail(url: at(1)),
            ),
          if (u.length > 2)
            Positioned(
              right: size * 0.02,
              bottom: size * 0.04,
              width: size * 0.28,
              height: size * 0.28,
              child: SpotThumbnail(url: at(2)),
            ),
          Positioned(
            left: 0,
            bottom: 0,
            width: big,
            height: big,
            child: Stack(
              fit: StackFit.expand,
              children: [
                SpotThumbnail(url: at(0)),
                if (badge != null) Center(child: badge),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A long grid (the library's albums, the new releases) laid out like a
/// coat: odd columns drop by half a blob and the blobs change
/// size a little, so six hundred albums don't become a checkered sheet.
/// It stays a grid — you scroll and scan by columns with the eye — but
/// no longer reads as a table.
class SpotGrid extends StatelessWidget {
  final int itemCount;
  final CoatItem Function(int index) itemAt;
  final EdgeInsets padding;

  /// The width the columns aim for.
  final double targetColumn;

  const SpotGrid({
    super.key,
    required this.itemCount,
    required this.itemAt,
    this.padding = EdgeInsets.zero,
    this.targetColumn = 150,
  });

  static const _sizes = [1.0, 0.86, 0.94, 0.8, 0.97, 0.88];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final inner = box.maxWidth - padding.horizontal;
        final columns = (inner / targetColumn).floor().clamp(2, 7);
        const gap = AppSpacing.lg;
        final tile = (inner - gap * (columns - 1)) / columns;
        final drop = tile * 0.32;
        return GridView.builder(
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: AppSpacing.sm,
            mainAxisExtent: tile + 56 + drop,
          ),
          itemCount: itemCount,
          itemBuilder: (context, i) {
            final col = i % columns;
            final f = _sizes[(i + col) % _sizes.length];
            final item = itemAt(i);
            return Padding(
              padding: EdgeInsets.only(
                top: col.isOdd ? drop : 0,
                bottom: col.isOdd ? 0 : drop,
              ),
              child: _GridSpot(item: item, size: tile * f, width: tile),
            );
          },
        );
      },
    );
  }
}

class _GridSpot extends StatefulWidget {
  final CoatItem item;
  final double size;
  final double width;

  const _GridSpot({
    required this.item,
    required this.size,
    required this.width,
  });

  @override
  State<_GridSpot> createState() => _GridSpotState();
}

class _GridSpotState extends State<_GridSpot> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.onTap,
        onLongPress: item.onLongPress,
        onSecondaryTap: item.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // The blob sits at the bottom left of its square: the
            // captions stay aligned with each other even if the blobs
            // change size.
            SizedBox(
              width: widget.width,
              height: widget.width,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: AnimatedScale(
                  scale: _hover ? 1.04 : 1,
                  duration: AppMotion.fast,
                  child: SizedBox.square(
                    dimension: widget.size,
                    child: SpotThumbnail(url: item.imageUrl),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            CoatCaption(
              title: item.title,
              subtitle: item.subtitle,
              align: TextAlign.start,
            ),
          ],
        ),
      ),
    );
  }
}
