import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../models/track.dart';
import '../providers.dart';
import 'artwork_pressable.dart';
import 'content_width.dart';
import 'thumbnail.dart';
import 'track_context_menu.dart';

/// A search video: the wide frame, as a blob like every
/// cover in the app, with the duration on top, the title on two lines and below
/// who published it and how many times it was viewed.
///
/// Tapping it plays it, like a song: that's why it's there (a
/// remix released only on YouTube). Right click, long press or "…"
/// open the track menu, where you save it, queue it or watch it.
class VideoCard extends ConsumerWidget {
  final Track video;
  final VoidCallback onTap;
  final double width;

  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.width = 248,
  });

  /// The frame's proportions: YouTube's.
  static const double aspect = 16 / 9;

  String get _subtitle => [
    video.author,
    if (video.playsShort case final views?) '$views views',
  ].join(' · ');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      playerProvider.select((s) => s.current?.id == video.id),
    );
    final height = width / aspect;
    final shape = SpotBorder(seed: video.thumbnailUrl, wobble: 0.55);

    void menu(Offset? at) =>
        showTrackMenu(context, ref, video, globalPosition: at);

    return SizedBox(
      width: width,
      child: GestureDetector(
        onSecondaryTapUp: (d) => menu(d.globalPosition),
        child: ArtworkPressable(
          onTap: onTap,
          onLongPress: () => menu(null),
          builder: (context, state) => Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SpotMotionBuilder(
                  builder: (context, t) => PressableArtwork(
                    state: state,
                    shape: shape.copyWith(
                      time: t,
                      music: SpotMotion.musicOf(context),
                    ),
                    child: SizedBox(
                      width: width,
                      height: height,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Spot(
                            seed: video.thumbnailUrl,
                            wobble: 0.55,
                            rim: Colors.white.withValues(alpha: 0.08),
                            child: Thumbnail(url: video.thumbnailUrl),
                          ),
                          // Inside the blob and away from the edge, which has
                          // lobes and indentations: in a corner it would be cut.
                          Positioned(
                            right: width * 0.13,
                            bottom: height * 0.15,
                            child: _Badge(
                              isCurrent: isCurrent,
                              duration: video.duration,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  video.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.titleSmall?.copyWith(
                    color: isCurrent ? context.colors.accent : null,
                  ),
                ),
                Text(
                  _subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.bodySmall?.copyWith(
                    color: context.colors.accentMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The duration, or the equalizer when the video is the one playing.
class _Badge extends StatelessWidget {
  final bool isCurrent;
  final Duration? duration;

  const _Badge({required this.isCurrent, required this.duration});

  @override
  Widget build(BuildContext context) {
    final d = duration;
    if (!isCurrent && d == null) return const SizedBox.shrink();
    final text = d == null
        ? null
        : '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isCurrent) ...[
            Icon(
              Icons.graphic_eq_rounded,
              size: 13,
              color: context.colors.accent,
            ),
            if (text != null) const SizedBox(width: 4),
          ],
          if (text != null)
            Text(
              text,
              style: context.texts.labelSmall?.copyWith(
                color: Colors.white,
                fontFeatures: AppTypography.tabular,
              ),
            ),
        ],
      ),
    );
  }
}

/// The row of videos, with the margins of the page's other rows.
class VideoRail extends StatelessWidget {
  final List<Track> videos;
  final void Function(Track video) onPlay;

  const VideoRail({super.key, required this.videos, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    // On the phone a bit narrower, so that a second one peeks
    // out: it's the sign that the row scrolls.
    final width = MediaQuery.sizeOf(context).width < 600 ? 232.0 : 264.0;
    // Frame + title on two lines + subtitle, like MediaCardRail.
    final height = width / VideoCard.aspect + 84;
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter + RailBleed.of(context),
        ),
        itemCount: videos.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.md),
        itemBuilder: (_, i) => VideoCard(
          video: videos[i],
          width: width,
          onTap: () => onPlay(videos[i]),
        ),
      ),
    );
  }
}
