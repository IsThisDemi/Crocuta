import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../design/spot.dart';
import '../services/artwork.dart';

/// Network image with error placeholder, used for YouTube thumbnails.
///
/// When [hiRes] is true the URL is re-targeted to the largest available
/// size (used by the full player so the artwork looks crisp instead of
/// upscaled). Falls back to the original URL if the hi-res size 404s.
class Thumbnail extends StatelessWidget {
  final String url;
  final BoxFit fit;
  final bool hiRes;

  /// Which part to keep when [fit] crops.
  final Alignment alignment;

  const Thumbnail({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.hiRes = false,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) {
      return _placeholder();
    }
    if (!hiRes) {
      return _image(url);
    }
    final target = hiResArtwork(url) ?? url;
    // Non-terminal errors (e.g. a missing maxresdefault) fall back to the
    // original low-res URL; only a hard failure shows the placeholder.
    return Image.network(
      target,
      fit: fit,
      alignment: alignment,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, _, _) => _image(url, highQuality: true),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return _placeholder();
      },
    );
  }

  Widget _image(String src, {bool highQuality = false}) {
    return Image.network(
      src,
      fit: fit,
      alignment: alignment,
      filterQuality: highQuality ? FilterQuality.high : FilterQuality.medium,
      errorBuilder: (_, _, _) => _placeholder(),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return _placeholder();
      },
    );
  }

  Widget _placeholder() {
    return Container(
      color: Colors.white.withValues(alpha: 0.06),
      child: Icon(
        Icons.music_note,
        color: Colors.white.withValues(alpha: 0.35),
        size: 28,
      ),
    );
  }
}

/// A cover cropped into a blob.
///
/// The default seed is the cover's address: the same song has the same
/// address wherever it appears, so the same blob in the list, in the queue,
/// in the album detail. An explicit [seed] is needed when the cover changes
/// but the blob must stay (a playlist that fills up, a mosaic).
///
/// The light outline keeps the shape readable even on dark covers, which
/// would otherwise vanish on the black background.
class SpotThumbnail extends StatelessWidget {
  final String url;
  final String? seed;

  /// How irregular: under 60px it's best to stay around 0.6,
  /// because a small, very crooked blob looks like a mistake.
  final double wobble;
  final bool hiRes;

  /// The clock of a live blob (see SpotClock); without it, it's still.
  final ValueListenable<double>? time;

  const SpotThumbnail({
    super.key,
    required this.url,
    this.seed,
    this.wobble = 1,
    this.hiRes = false,
    this.time,
  });

  @override
  Widget build(BuildContext context) {
    return Spot(
      seed: seed ?? url,
      wobble: wobble,
      rim: Colors.white.withValues(alpha: 0.08),
      time: time,
      child: Thumbnail(url: url, hiRes: hiRes),
    );
  }
}
