import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../design/accent.dart';
import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../models/lyrics.dart';
import '../providers.dart';
import '../services/artwork.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/content_width.dart';
import '../widgets/artwork_backdrop.dart';

class LyricsScreen extends ConsumerWidget {
  final String title;
  final String artist;

  const LyricsScreen({super.key, required this.title, required this.artist});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerProvider.select((s) => s.current));
    final art = track?.thumbnailUrl ?? '';
    final backdrop = ref.watch(backdropColorProvider(art));
    return AccentScope(
      // Same tint as the player: they are two faces of the same track, and
      // one of the two had been left on a flat black background.
      artworkUrl: art,
      child: GlassScaffold(
        background: ArtworkBackdrop(
          artUrl: hiResArtwork(art) ?? art,
          baseColor: backdrop.valueOrNull ?? Colors.black,
          palette: ref.watch(artworkPaletteProvider(art)).valueOrNull,
          trackId: track?.id ?? '',
        ),
        statusBarStyle: GlassStatusBarStyle.light,
        topEdgeFade: hasStatusBarFade,
        topEdgeFadeExtent: statusBarOnlyFade,
        appBar: const AppTopBar(title: 'Lyrics'),
        body: Material(
          type: MaterialType.transparency,
          child: LyricsView(title: title, artist: artist),
        ),
      ),
    );
  }
}

/// The synced text, without a page around it: the current line in the
/// center, the others faded, tap a line to jump to it.
///
/// It stands alone because the playing track shows it in place of the
/// cover, like Apple Music, instead of opening a separate page.
class LyricsView extends ConsumerStatefulWidget {
  final String title;
  final String artist;

  /// The space above the first line. Normally the glass bar's; inside the
  /// player there is no bar and a hairline is enough.
  final double? topInset;

  /// The size of the lines. 26 points in a phone column; in the two-column
  /// player, on a wide window, the text has half the window and is read from
  /// farther away: there it goes bigger, like Apple Music on the Mac.
  final double fontSize;

  /// How wide the column of lines can be.
  final double maxWidth;

  const LyricsView({
    super.key,
    required this.title,
    required this.artist,
    this.topInset,
    this.fontSize = 26,
    this.maxWidth = 620,
  });

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  /// A key per line, so it can be centered by asking the framework
  /// instead of computing its position by hand.
  final _keys = <int, GlobalKey>{};

  int _activeIndex = -1;
  List<LyricsLine> _lines = const [];

  /// You are scrolling the text.
  ///
  /// Like Apple: while you scroll, the lines all come back sharp and the
  /// text stops chasing the track — otherwise it would tear you away
  /// from the line you are looking for. Three seconds after you stop,
  /// it resumes following.
  bool _browsing = false;
  Timer? _resume;

  @override
  void dispose() {
    _resume?.cancel();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    final byUser =
        (n is ScrollStartNotification && n.dragDetails != null) ||
        (n is ScrollUpdateNotification && n.dragDetails != null);
    if (byUser) {
      _resume?.cancel();
      if (!_browsing) setState(() => _browsing = true);
    } else if (n is ScrollEndNotification && _browsing) {
      _resume?.cancel();
      _resume = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() => _browsing = false);
        _centre(_activeIndex);
      });
    }
    return false;
  }

  /// The current line: the last one whose moment has already passed.
  int _indexAt(Duration position) {
    var current = -1;
    for (var i = 0; i < _lines.length; i++) {
      if (_lines[i].time <= position) current = i;
    }
    return current;
  }

  void _syncTo(Duration position) {
    final next = _indexAt(position);
    if (next == _activeIndex) return;
    setState(() => _activeIndex = next);
    // After the frame, not inside it: changing the active line changes size
    // and number of rows, so computing the scroll right away computes it on
    // the old geometry and the line ends up off center.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_browsing) _centre(next);
    });
  }

  /// Brings the active line to the center of the readable part.
  ///
  /// `ensureVisible` with alignment 0.5 puts it in the center of the
  /// viewport; the viewport however also passes under the top bar, so
  /// without discounting it the line would end up lower than the visible
  /// center.
  void _centre(int index) {
    final key = _keys[index];
    final ctx = key?.currentContext;
    // No ScrollController: `ensureVisible` finds the Scrollable containing
    // the line by itself. Keeping one meant it could be left detached — and
    // it happened: the `hasClients` guard was always false and the text
    // stopped following the track, silently.
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.5,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      duration: AppMotion.base,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = ref.watch(
      lyricsProvider('${widget.title}|${widget.artist}'),
    );
    // Outside build: updating the index while building meant calling
    // setState inside build, which Flutter forbids and which here only
    // worked by luck.
    ref.listen<Duration>(
      playerProvider.select((s) => s.position),
      (_, p) => _syncTo(p),
    );

    return lyrics.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => const _Empty(message: 'Lyrics unavailable.'),
      data: (data) {
        if (data == null || data.lines.isEmpty) {
          return const _Empty(message: 'No lyrics for this song.');
        }
        if (!identical(_lines, data.lines)) {
          _lines = data.lines;
          _keys.clear();
          // On first load the current line can be halfway through the
          // track: it must be centered right away, not the next line.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _syncTo(ref.read(playerProvider).position);
          });
        }
        return NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: _LyricsList(
            lines: data.lines,
            activeIndex: _activeIndex,
            browsing: _browsing,
            keys: _keys,
            topInset: widget.topInset ?? topBarInset(context),
            fontSize: widget.fontSize,
            maxWidth: widget.maxWidth,
            onTapLine: (i) {
              // Tapping a line also means stopping the search: it goes back
              // to following right away, from there.
              _resume?.cancel();
              setState(() => _browsing = false);
              ref.read(playerProvider.notifier).seek(data.lines[i].time);
            },
          ),
        );
      },
    );
  }
}

class _LyricsList extends StatelessWidget {
  final List<LyricsLine> lines;
  final int activeIndex;
  final bool browsing;
  final Map<int, GlobalKey> keys;
  final double topInset;
  final double fontSize;
  final double maxWidth;
  final void Function(int) onTapLine;

  const _LyricsList({
    required this.lines,
    required this.activeIndex,
    required this.browsing,
    required this.keys,
    required this.topInset,
    required this.fontSize,
    required this.maxWidth,
    required this.onTapLine,
  });

  @override
  Widget build(BuildContext context) {
    // A Column inside a scroll, not a fixed-height ListView: the lines wrap,
    // and with `itemExtent` the long ones got cut. A text fits in about a
    // hundred rows, building them all isn't heavy — and in exchange
    // `ensureVisible` works even on a distant line, which with a lazy list
    // wouldn't have been built yet.
    // Narrower than the lists, not wider: a line of text two monitors long
    // is unreadable, and this page is only text.
    return ContentWidth(
      maxWidth: maxWidth,
      child: SingleChildScrollView(
        // At the top the glass bar's space, which floats over the text: with
        // less, the first lines stayed behind. At the bottom enough for
        // the last line to reach the center too.
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          topInset,
          AppSpacing.lg,
          AppSpacing.huge * 4,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < lines.length; i++)
              _Line(
                key: keys.putIfAbsent(i, GlobalKey.new),
                text: lines[i].text,
                active: i == activeIndex,
                fontSize: fontSize,
                // How far it is from the current line: the farther, the
                // blurrier. When still, not while you scroll.
                distance: browsing || activeIndex < 0
                    ? 0
                    : (i - activeIndex).abs(),
                onTap: () => onTapLine(i),
              ),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final String text;
  final bool active;
  final int distance;
  final double fontSize;
  final VoidCallback onTap;

  const _Line({
    super.key,
    required this.text,
    required this.active,
    required this.distance,
    required this.fontSize,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // All lines at the same size, like Apple. Before, the current line went
    // from 17 to 26 points: it changed the number of rows, all the text
    // below shifted, and the page jumped at every line. Now only how much
    // is seen changes, not how much space it takes.
    final blur = distance == 0 ? 0.0 : (distance.clamp(1, 4) * 1.1);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: blur),
            duration: AppMotion.slow,
            curve: Curves.easeOut,
            builder: (context, sigma, child) => sigma < 0.05
                ? child!
                : ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                    child: child,
                  ),
            child: AnimatedDefaultTextStyle(
              duration: AppMotion.base,
              curve: Curves.easeOut,
              style: TextStyle(
                fontFamily: AppTypography.display,
                fontSize: fontSize,
                height: 1.18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                // The current line in the track's color, the others dimmed:
                // on Blob's black background the accent reads well, and ties
                // the text to the cover and the play button.
                color: active
                    ? context.colors.accent
                    : Colors.white.withValues(alpha: 0.30),
              ),
              child: Text(text),
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String message;

  const _Empty({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 56,
              color: Colors.white.withValues(alpha: 0.25),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.texts.bodyLarge?.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
