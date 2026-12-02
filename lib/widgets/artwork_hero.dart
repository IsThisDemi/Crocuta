import 'package:flutter/material.dart';

import '../design/spot.dart';

import 'thumbnail.dart';

/// The tag of the cover that flies between mini player and player.
///
/// Only one: there is only one track playing, and the cover is always
/// its own.
const nowPlayingArtworkTag = 'now-playing-artwork';

/// The cover of the track being played, ready to fly.
///
/// [enabled] exists for a specific case: with the bar collapsed there are
/// two mini players — the one in the capsule that retracts and the one
/// inside the bar — and two Heroes with the same tag in the same route
/// trigger an assertion on the first flight. The tag is carried only by the
/// one that is visible.
class ArtworkHero extends StatelessWidget {
  final String url;
  final double radius;
  final Widget child;
  final bool enabled;

  const ArtworkHero({
    super.key,
    required this.url,
    required this.radius,
    required this.child,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Hero(
      tag: nowPlayingArtworkTag,
      flightShuttleBuilder: (_, animation, _, _, _) =>
          _Flight(url: url, animation: animation),
      child: child,
    );
  }
}

/// What is seen during the flight.
///
/// The thumbnail, not the high-resolution cover: the player's one is often
/// not there yet on opening, and the flight would show the grey
/// placeholder for its whole duration. The thumbnail is already in
/// memory — the mini player has just drawn it — and when the flight ends
/// the big one takes its place.
///
/// The corners go from the mini player's (8) to the player's
/// (28): the animation goes from 0 to 1 on the way there and from 1 to 0 on the
/// way back, so the same computation works in both directions.
class _Flight extends StatelessWidget {
  final String url;
  final Animation<double> animation;

  const _Flight({required this.url, required this.animation});

  @override
  Widget build(BuildContext context) {
    // The blob is the same at every size (same seed, the cover):
    // during the flight it only grows, and the mini player and the player
    // really show the same shape.
    return Spot(
      seed: url,
      still: true,
      child: Thumbnail(url: url, fit: BoxFit.cover),
    );
  }
}
