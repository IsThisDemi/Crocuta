import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import 'artwork_pressable.dart';
import 'content_width.dart';
import 'thumbnail.dart';

/// A square (or circular) artwork card with a title and optional subtitle.
///
/// One widget for every horizontal rail in the app: recently played,
/// favourites, search results for albums and playlists, artist carousels.
/// Each of those used to ship its own copy with slightly different sizes,
/// radii and shadows.
class MediaCard extends StatelessWidget {
  final String imageUrl;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  final double width;

  /// Artists are centred under their blob, like the round photos of
  /// before; the shape is a blob for everyone.
  final bool circle;

  /// A drawn cover in place of the image: that of the smart playlists,
  /// which do not have a single image.
  final Widget? cover;

  /// The blob's seed, when [imageUrl] is not enough: a drawn cover must
  /// have the same blob it has on its own page.
  final String? seed;

  const MediaCard({
    super.key,
    required this.imageUrl,
    required this.title,
    this.subtitle,
    this.onTap,
    this.onLongPress,
    this.width = 134,
    this.circle = false,
    this.cover,
    this.seed,
  });

  @override
  Widget build(BuildContext context) {
    // Covers and artists are all blobs: no more circles and rounded
    // squares. The seed is the image's address, as in [SpotThumbnail], so
    // the card has the same blob as the row and the detail; the same shape
    // goes to the mouse veil.
    // Drawn covers ([cover]) often have no address: without a [seed] they
    // take the title, otherwise they would all have the same blob.
    final seed = this.seed ?? (imageUrl.isEmpty ? title : imageUrl);
    final shape = SpotBorder(seed: seed);

    return SizedBox(
      width: width,
      // The reaction is done by the cover alone, on its shape: an InkWell
      // lit a box around cover and title, square even under an artist's
      // round photo.
      child: ArtworkPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        builder: (context, state) => Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
          child: Column(
            crossAxisAlignment: circle
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // No shadow: a rectangular shadow behind a blob shows as a
              // box that has nothing to do with the shape.
              SpotMotionBuilder(
                builder: (context, t) => PressableArtwork(
                  state: state,
                  shape: shape.copyWith(
                    time: t,
                    music: SpotMotion.musicOf(context),
                  ),
                  child: SizedBox.square(
                    dimension: width,
                    child: Spot(
                      seed: seed,
                      rim: Colors.white.withValues(alpha: 0.08),
                      child: cover ?? Thumbnail(url: imageUrl),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: circle ? TextAlign.center : TextAlign.start,
                style: context.texts.titleSmall,
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: circle ? TextAlign.center : TextAlign.start,
                  style: context.texts.bodySmall?.copyWith(
                    color: context.colors.accentMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A horizontal rail of [MediaCard]s with the app's standard gutters.
class MediaCardRail extends StatelessWidget {
  final int itemCount;
  final Widget Function(BuildContext, int) itemBuilder;
  final double height;

  const MediaCardRail({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    // Tall enough for a title on TWO lines plus the subtitle.
    //
    // With 196 only a one-line title fit: a chart called "Daily Top Music
    // Videos - Italy" was enough to overflow by six pixels. The sum is: 4
    // of margin + 134 of cover + 8 + two lines of title + one of subtitle
    // + 4.
    this.height = 212,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // It starts aligned with the column's text, but scrolls to the
        // window's edge when the page allows it (RailBleed).
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter + RailBleed.of(context),
        ),
        itemCount: itemCount,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
        itemBuilder: itemBuilder,
      ),
    );
  }
}
