import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/accent.dart';
import '../design/app_theme.dart';
import '../design/chrome.dart';
import '../design/spot.dart';
import '../providers.dart';
import '../services/party.dart';
import '../services/mini_player_window.dart';
import '../services/karaoke.dart';
import '../services/player_state.dart';
import '../services/sleep_timer.dart';
import '../widgets/airplay_button.dart';
import '../widgets/artwork_hero.dart';
import '../widgets/album_link.dart';
import '../widgets/artist_links.dart';
import '../widgets/glass_surfaces.dart';
import '../widgets/progress_fill.dart';
import '../widgets/content_width.dart';
import '../widgets/drawer_dismiss.dart';
import '../widgets/spot_slider.dart';
import '../widgets/accent_glow.dart';
import '../widgets/seek_bar.dart';
import '../widgets/spot_controls.dart';
import '../widgets/section_header.dart';
import 'queue_screen.dart';
import '../widgets/thumbnail.dart';
import '../widgets/track_tile.dart';
import 'eq_screen.dart';
import 'lyrics_screen.dart';
import 'party_screen.dart';
import '../models/track.dart';
import 'video_screen.dart';
import '../widgets/motion_cover.dart';
import '../widgets/player_keys.dart';
import '../widgets/connect_views.dart';

/// What occupies the top part of the player.
enum _Pane { artwork, lyrics, queue }

class NowPlayingScreen extends ConsumerStatefulWidget {
  /// The panel open on arrival: 'lyrics' or 'queue'. Used by the README
  /// photos (lib/dev/readme_shots.dart); normally it opens on the
  /// cover.
  final String? initialPane;

  const NowPlayingScreen({super.key, this.initialPane});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  /// Lyrics and queue open in here, in place of the cover, as in
  /// Apple Music. Before they were separate pages: you left the player to
  /// read the lyrics, and to get back to the controls you had to reopen it.
  /// The looping music video is shown in place of the cover: no
  /// emboss, which belongs to the still cover.
  bool _videoCover = false;

  late _Pane _pane = switch (widget.initialPane) {
    'lyrics' => _Pane.lyrics,
    'queue' => _Pane.queue,
    _ => _Pane.artwork,
  };

  void _toggle(_Pane pane) =>
      setState(() => _pane = _pane == pane ? _Pane.artwork : pane);

  /// From this width lyrics and queue do not take the place of the
  /// cover but sit beside it, like Apple Music on the Mac: below it, in
  /// a wide window, the panel was a phone column between two empty
  /// bands, and the controls vanished to make room for it.
  static const double _wideMin = 900;

  /// How long the player's column takes to slide sideways.
  static const Duration _slide = Duration(milliseconds: 480);

  @override
  Widget build(BuildContext context) {
    // Only the fields this screen really draws.
    //
    // Before, it watched the player's whole state, and the position changes
    // five to ten times a second: the whole tree — blurred background
    // included — was rebuilt at that rate. During a drag at
    // 60fps that means a rebuild every six to twelve frames, which is
    // felt as a series of regular stutters while scrolling. The progress
    // bar watches the position by itself.
    // Shuffle, repeat and AutoMix are no longer here: the "…" button
    // that shows them watches them, and changing them does not rebuild
    // the player.
    final (track, error, isLoading, isPlaying) = ref.watch(
      playerProvider.select(
        (s) => (s.current, s.error, s.isLoading, s.isPlaying),
      ),
    );

    if (track == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Now playing')),
        body: const Center(child: Text('Nothing is playing.')),
      );
    }

    final notifier = ref.read(playerProvider.notifier);
    final paneOpen = _pane != _Pane.artwork;

    final artwork = Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        // When paused the cover shrinks a little and comes back big when
        // it restarts, as in Apple Music: the state reads from afar, without
        // looking for the button. During loading it stays big, otherwise
        // between one track and the next it would pulse.
        child: AnimatedScale(
          scale: isPlaying || isLoading ? 1.0 : 0.84,
          duration: const Duration(milliseconds: 450),
          curve: isPlaying || isLoading
              ? Curves.easeOutBack
              : Curves.easeOutCubic,
          // The cover is a blob, with the blobs of its colours around it.
          // A margin is kept on the right and bottom left for the
          // satellites, which come out of the box.
          child: LayoutBuilder(
            builder: (context, box) {
              final side = math.min(box.maxWidth * 0.84, box.maxHeight * 0.94);
              return Center(
                child: ArtworkHero(
                  url: track.thumbnailUrl,
                  radius: 28,
                  child: SpotCover(
                    url: track.thumbnailUrl,
                    size: side,
                    // Embossed, but not while the music video plays.
                    liftUrl: _videoCover ? null : track.thumbnailUrl,
                    // The looping music video, muted, when there is one. Hold
                    // to turn it off, or watch the real video.
                    child: GestureDetector(
                      onLongPressStart: (d) =>
                          _coverMenu(context, track, d.globalPosition),
                      onSecondaryTapDown: (d) =>
                          _coverMenu(context, track, d.globalPosition),
                      child: MotionCover(
                        track: track,
                        onVideo: (on) => setState(() => _videoCover = on),
                        cover: Thumbnail(
                          url: track.thumbnailUrl,
                          fit: BoxFit.cover,
                          hiRes: true,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    final linkStyle = context.texts.bodyLarge?.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: Colors.white.withValues(alpha: 0.85),
    );
    final details = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      // The heart next to the title, like Apple Music's star: it is a
      // judgement on this track, and sits with its name. Alone at the top,
      // at the opposite corner from the arrow, it looked like a page command.
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.displaySmall?.copyWith(fontSize: 40, height: 1.0),
                ),
                const SizedBox(height: 4),
                // Between title and performers: the album is a datum of the
                // track, not of whoever plays it. From above you read the
                // title, where it is, and whose it is.
                AlbumLink(track: track, style: linkStyle),
                const SizedBox(height: 4),
                // The performers in the track's colour, muted: the Builder
                // reads the accent of the player's AccentScope, which sits
                // under this screen's context.
                Builder(
                  builder: (context) => ArtistLinks(
                    track: track,
                    style: linkStyle?.copyWith(
                      color: context.colors.accentMuted,
                    ),
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      error,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          const _FavButton(),
          // The toggles (shuffle, AutoMix, infinite queue, repeat,
          // timer) in a menu next to the heart, like Apple Music's "…":
          // they were a row of five icons above the play, and with the
          // other two rows the player showed fifteen. The ones that are
          // on stay in view, small, inside the button.
          const _MoreButton(),
        ],
      ),
    );

    // With lyrics or queue open the cover becomes a row, as in Apple
    // Music: it stays clear what is playing, and all the space goes to the
    // panel.
    final Widget top = switch (_pane) {
      _Pane.artwork => Column(
        children: [
          const SizedBox(height: 8),
          Expanded(child: artwork),
          const SizedBox(height: 28),
          details,
        ],
      ),
      _Pane.lyrics || _Pane.queue => Column(
        children: [
          _CompactHeader(
            onTap: () => setState(() => _pane = _Pane.artwork),
            sing: _pane == _Pane.lyrics,
          ),
          if (_pane == _Pane.lyrics) const _SingBar(),
          Expanded(child: _EdgeFade(child: _paneView(track, _pane))),
        ],
      ),
    };

    // In a Builder: the track's colour is set by the AccentScope below,
    // and the screen's context sits above it. Read from there, the
    // toggles that were on stayed on the brand purple at every track.
    final controls = Builder(
      builder: (context) {
        return Column(
          children: [
            const SizedBox(height: 16),
            const SeekBar(),
            const SizedBox(height: 10),
            // Previous and next as big glyphs, without a circle.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PlayerGlyph(
                  icon: Icons.skip_previous_rounded,
                  tooltip: 'Previous',
                  onTap: notifier.previous,
                ),
                const SizedBox(width: 20),
                SpotPlayButton(
                  loading: isLoading,
                  playing: isPlaying,
                  onPressed: notifier.toggle,
                  size: 74,
                ),
                const SizedBox(width: 20),
                PlayerGlyph(
                  icon: Icons.skip_next_rounded,
                  tooltip: 'Next',
                  onTap: notifier.next,
                ),
              ],
            ),
            const SizedBox(height: 6),
            // The volume under the play, as in Apple Music: on the Mac and on
            // a phone with headphones it is the control sought most often
            // after the play, and before it was only in the keyboard keys.
            const _VolumeBar(),
            const SizedBox(height: 10),
            // Row 3: Apple Music's bottom row — lyrics, audio output,
            // queue — plus the equalizer, which is a sound setting
            // like the output. They are always in the same place, open or
            // closed.
            _PaneBar(
              pane: _pane,
              onLyrics: () => _toggle(_Pane.lyrics),
              onQueue: () => _toggle(_Pane.queue),
              // A sheet over the player, not a page: you adjust the sound
              // without losing sight of the track, and it closes with a
              // gesture.
              onEq: () => showEqSheet(context),
              // The real music video, to watch: the track stops and restarts
              // on closing.
              onVideo: () => VideoScreen.open(context, track),
            ),
            const SizedBox(height: 12),
          ],
        );
      },
    );

    // Esc closes, like a sheet on the Mac: on desktop the little bar is
    // clickable, but the hand is already on the keyboard.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: DrawerDismiss(
          child: AccentScope(
            // As for album and artist: the colour is dictated by the cover
            // playing. Without this the screen stayed on the brand purple
            // while the background already followed the artwork.
            artworkUrl: track.thumbnailUrl,
            child: Scaffold(
              // Apple Music style: blurred cover spanning the whole background,
              // dimmed for legibility, plus a coloful gradient that adapts to the
              // artwork as the track changes.
              body: Stack(
                fit: StackFit.expand,
                children: [
                  // Black, with the track's colour rising from behind the
                  // cover. It used to be the full-screen blurred cover:
                  // in Macchia the base is black and the colour is a light, not
                  // a wall, so the blobs stand out from the background.
                  Builder(
                    builder: (context) => AccentGlow(
                      color: context.colors.accent,
                      second: ref
                          .watch(artworkPaletteProvider(track.thumbnailUrl))
                          .valueOrNull
                          ?.swatches
                          .skip(1)
                          .firstOrNull,
                    ),
                  ),
                  SafeArea(
                    child: Padding(
                      // The window's traffic lights float over the content:
                      // without this margin the player bar ends up under them.
                      padding: EdgeInsets.only(top: topWindowInset(context)),
                      child: Column(
                        children: [
                          // On the phone the little bar has its own row; on
                          // desktop it floats above (see below) and does not
                          // steal height from the controls and the cover.
                          if (!_GrabberState._desktop)
                            const DrawerHandle(child: _Grabber()),
                          Expanded(
                            // The player takes up exactly one screen: the
                            // suggestions are below and reached by scrolling.
                            // The height here is fixed (not a minimum) so the
                            // cover can use Expanded to take the
                            // space that is left: inside a scroll the height
                            // would be unbounded and Expanded would have
                            // nothing to start from.
                            child: LayoutBuilder(
                              builder: (context, constraints) => SingleChildScrollView(
                                // With lyrics or queue open the panel scrolls,
                                // not the player: two scrolls one inside
                                // the other would fight over the same gesture.
                                physics: paneOpen
                                    ? const NeverScrollableScrollPhysics()
                                    : DrawerDismiss.physicsOf(context),
                                child: Column(
                                  children: [
                                    SizedBox(
                                      // A single screen as long as there is
                                      // space, but with a minimum: below it,
                                      // the fixed block (title on two lines,
                                      // artists, album, seek and controls)
                                      // does not compress further and broke
                                      // through. With the minimum the scroll
                                      // that already wraps everything takes
                                      // over.
                                      // 480 and not 560: below that, in a
                                      // Mac window that is not very tall, the
                                      // bottom row ended up past the edge.
                                      // The cover shrinks to make room.
                                      height: constraints.maxHeight < _minHeight
                                          ? _minHeight
                                          : constraints.maxHeight,
                                      child: constraints.maxWidth >= _wideMin
                                          ? _wide(
                                              constraints.maxWidth,
                                              track: track,
                                              player: Column(
                                                children: [
                                                  const SizedBox(height: 8),
                                                  Expanded(child: artwork),
                                                  const SizedBox(height: 28),
                                                  details,
                                                  controls,
                                                ],
                                              ),
                                            )
                                          : ContentWidth(
                                              child: Column(
                                                children: [
                                                  Expanded(
                                                    child: AnimatedSwitcher(
                                                      duration: AppMotion.base,
                                                      switchInCurve:
                                                          Curves.easeOutCubic,
                                                      switchOutCurve:
                                                          Curves.easeInCubic,
                                                      layoutBuilder:
                                                          (current, previous) =>
                                                              Stack(
                                                                fit: StackFit
                                                                    .expand,
                                                                children: [
                                                                  ...previous,
                                                                  ?current,
                                                                ],
                                                              ),
                                                      child: KeyedSubtree(
                                                        key: ValueKey(_pane),
                                                        child: top,
                                                      ),
                                                    ),
                                                  ),
                                                  controls,
                                                ],
                                              ),
                                            ),
                                    ),
                                    // Outside the box one screen tall:
                                    // reached by scrolling. With an open
                                    // panel not: there is no scrolling.
                                    if (!paneOpen) ...[
                                      _SuggestedSection(
                                        videoId: track.id,
                                        artist: track.author,
                                      ),
                                      const SizedBox(height: 40),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // On desktop the little bar floats at the top, above the
                  // full-screen player: it appears with the mouse nearby.
                  if (_GrabberState._desktop)
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _Grabber(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The height below which the player stops fitting in one screen and
  /// starts to scroll: that of the fixed block (title, bar, controls,
  /// bottom row) with a small cover.
  static const double _minHeight = 480;

  /// Lyrics or queue of the track [track], as a player panel. With
  /// [width] it is the right column of the wide player.
  Widget _paneView(Track track, _Pane pane, {double? width}) {
    if (pane == _Pane.queue) return const QueueScreen(embedded: true);
    return LyricsView(
      // A new track is a new text: without a key the state (active
      // line, scroll) passed from one to the other.
      key: ValueKey(track.id),
      title: track.title,
      artist: track.author,
      topInset: AppSpacing.xl,
      // In the wide column Apple Music's body on the Mac: the text is
      // read from further away, and the space is there.
      fontSize: width == null ? 26 : (width >= 600 ? 32 : 28),
      maxWidth: width == null ? 620 : 760,
    );
  }

  /// The player on a wide window: with lyrics or queue open the player's
  /// column (cover, title, bar, controls) slides to the left and
  /// the panel takes the rest, at full height. Closed, the column
  /// returns to the centre and the page is identical to the narrow one.
  ///
  /// The column stays whole, it does not become the phone's compact row:
  /// on a Mac the space is there, and the text is easier to follow with the
  /// cover and the controls beside it.
  Widget _wide(double width, {required Track track, required Widget player}) {
    final open = _pane != _Pane.artwork;
    final margin = math.max(AppSpacing.lg, width * 0.04);
    final closedWidth = math.min(620.0, width);
    final openWidth = (width * 0.4).clamp(380.0, 560.0);
    final panelLeft = margin + openWidth + AppSpacing.xl;
    final panelWidth = width - panelLeft - margin;
    return Stack(
      children: [
        // It slides instead of jumping: you see where the cover goes, and the
        // panel enters the space it leaves.
        AnimatedPositioned(
          duration: _slide,
          curve: Curves.easeInOutCubic,
          top: 0,
          bottom: 0,
          left: open ? margin : (width - closedWidth) / 2,
          width: open ? openWidth : closedWidth,
          child: player,
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: panelLeft,
          width: panelWidth,
          // The switcher keeps the old panel while it fades, and then
          // removes it: a hidden text must not stay chasing the track.
          child: AnimatedSwitcher(
            duration: _slide,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0.08, 0),
                  end: Offset.zero,
                ).animate(anim),
                child: child,
              ),
            ),
            child: !open
                ? const SizedBox.expand(key: ValueKey('none'))
                : KeyedSubtree(
                    key: ValueKey(_pane),
                    child: Column(
                      children: [
                        // The karaoke microphone: in the narrow column
                        // it sits in the track's row, here at the top of the
                        // text.
                        if (_pane == _Pane.lyrics) ...[
                          const Padding(
                            padding: EdgeInsets.only(top: AppSpacing.sm),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: _SingToggle(),
                            ),
                          ),
                          const _SingBar(),
                        ],
                        Expanded(
                          child: _EdgeFade(
                            child: _paneView(track, _pane, width: panelWidth),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _coverMenu(
    BuildContext context,
    Track track,
    Offset position,
  ) async {
    final animated = ref.read(motionCoverProvider);
    final picked = await showGlassMenu<String>(
      context: context,
      globalPosition: position,
      items: [
        GlassMenuItem(
          value: 'video',
          icon: Icons.smart_display_rounded,
          label: 'Watch video',
        ),
        GlassMenuItem(
          value: 'motion',
          icon: animated
              ? Icons.motion_photos_off_rounded
              : Icons.motion_photos_on_rounded,
          label: animated
              ? 'Turn off animated cover'
              : 'Turn on animated cover',
        ),
      ],
    );
    if (!context.mounted) return;
    switch (picked) {
      case 'video':
        await VideoScreen.open(context, track);
      case 'motion':
        await ref.read(motionCoverProvider.notifier).set(!animated);
    }
  }
}

IconData _repeatIcon(RepeatMode mode) => switch (mode) {
  RepeatMode.off => Icons.repeat,
  RepeatMode.all => Icons.repeat,
  RepeatMode.one => Icons.repeat_one,
};

/// The little bar at the top, like Apple Music: in place of the arrow and
/// the "Now playing" title, which said with two objects what the drawer's
/// shape says by itself.
///
/// On the phone it is dragged down (DrawerDismiss does it) or tapped. On
/// desktop, where a screen cannot be dragged, it is a button, and it is not
/// visible: the player stays full screen, clean, and the little bar appears
/// only with the mouse in the top strip — like a video's controls. A
/// click closes; Esc does the same.
class _Grabber extends StatefulWidget {
  const _Grabber();

  @override
  State<_Grabber> createState() => _GrabberState();
}

class _GrabberState extends State<_Grabber> {
  bool _hover = false;

  /// The mouse in the top strip: only then, on desktop, is it visible.
  bool _near = false;

  static final bool _desktop = !(Platform.isIOS || Platform.isAndroid);

  @override
  Widget build(BuildContext context) {
    final grabber = _pill(context);
    if (!_desktop) return grabber;
    return MouseRegion(
      opaque: false,
      onEnter: (_) => setState(() => _near = true),
      onExit: (_) => setState(() => _near = false),
      child: SizedBox(
        width: double.infinity,
        child: AnimatedOpacity(
          duration: AppMotion.base,
          opacity: _near ? 1 : 0,
          child: IgnorePointer(ignoring: !_near, child: grabber),
        ),
      ),
    );
  }

  Widget _pill(BuildContext context) {
    // On the right the devices button (Crocuta Connect), which is only there
    // when there is another Crocuta on the network.
    return Stack(
      alignment: Alignment.center,
      children: [
        _bar(context),
        const Positioned(right: 4, child: ConnectButton()),
      ],
    );
  }

  Widget _bar(BuildContext context) {
    return Center(
      child: Tooltip(
        message: 'Close',
        waitDuration: const Duration(milliseconds: 600),
        child: Semantics(
          button: true,
          label: 'Close player',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(),
              // Bigger than the little bar: it can be grabbed without aiming.
              child: SizedBox(
                width: 96,
                // On desktop a taller strip, which the mouse finds
                // without searching for it.
                height: _desktop ? 44 : 28,
                child: Center(
                  child: AnimatedContainer(
                    duration: AppMotion.fast,
                    width: _hover ? 44 : 38,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(
                        alpha: _hover ? 0.75 : 0.4,
                      ),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The track in one row, above lyrics and queue. Tapping it brings the
/// cover back.
/// The playing track's heart: a bare icon next to the title,
/// not a glass circle.
class _FavButton extends ConsumerWidget {
  const _FavButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerProvider.select((s) => s.current));
    if (track == null) return const SizedBox.shrink();
    final isFav = ref.watch(
      favoritesProvider.select((f) => f.any((t) => t.id == track.id)),
    );
    return IconButton(
      tooltip: isFav ? 'Remove from Liked Songs' : 'Add to Liked Songs',
      onPressed: () => ref.read(favoritesProvider.notifier).toggle(track),
      icon: AnimatedSwitcher(
        duration: AppMotion.fast,
        transitionBuilder: (child, anim) =>
            ScaleTransition(scale: anim, child: child),
        child: Icon(
          isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          key: ValueKey(isFav),
          size: 26,
          color: isFav
              ? context.colors.favorite
              : Colors.white.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

class _CompactHeader extends ConsumerWidget {
  final VoidCallback onTap;

  /// With the lyrics open: next to the heart the karaoke microphone, as in
  /// Apple Music Sing, which is right there.
  final bool sing;

  const _CompactHeader({required this.onTap, this.sing = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerProvider.select((s) => s.current));
    if (track == null) return const SizedBox.shrink();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
        child: Row(
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox.square(
                  dimension: 56,
                  child: Thumbnail(url: track.thumbnailUrl, fit: BoxFit.cover),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.bodyMedium?.copyWith(
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
            if (sing) const _SingToggle(),
            const _FavButton(),
            // Here too: with lyrics or queue open, on the phone, the
            // toggles must not disappear.
            const _MoreButton(),
          ],
        ),
      ),
    );
  }
}

/// The karaoke microphone, like Apple Music Sing.
class _SingToggle extends ConsumerWidget {
  const _SingToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _Toggle(
      icon: Icons.mic_none_rounded,
      activeIcon: Icons.mic_rounded,
      tooltip: 'Sing: lower the vocals',
      active: ref.watch(karaokeProvider.select((k) => k.enabled)),
      progress: ref.watch(karaokeProvider.select((k) => k.preparing)),
      onTap: () => ref
          .read(playerProvider.notifier)
          .setKaraoke(!ref.read(karaokeProvider).enabled),
    );
  }
}

/// Under the header, with karaoke on and the backing ready: how much vocal
/// remains.
class _SingBar extends ConsumerWidget {
  const _SingBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final k = ref.watch(karaokeProvider);
    final accent = context.colors.accent;
    Widget child;
    if (!k.enabled) {
      child = const SizedBox.shrink();
    } else if (k.preparing != null) {
      // While it is preparing, the microphone filling up says so.
      child = const SizedBox.shrink();
    } else {
      child = Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Row(
          children: [
            Icon(Icons.mic_off_rounded, size: 16, color: accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SpotSlider(
                  seed: 'voice',
                  height: 36,
                  value: k.voice,
                  label: (v) => '${(v * 100).round()}%',
                  semanticLabel: 'Voice',
                  onChanged: ref.read(playerProvider.notifier).setKaraokeVoice,
                ),
              ),
            ),
            Icon(
              Icons.mic_rounded,
              size: 16,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ],
        ),
      );
    }
    return AnimatedSize(
      duration: AppMotion.base,
      curve: Curves.easeOutCubic,
      child: child,
    );
  }
}

/// Fades lyrics and queue towards the edges instead of cutting them off
/// sharply, as Apple does: you can tell the panel continues above and below.
class _EdgeFade extends StatelessWidget {
  final Widget child;

  const _EdgeFade({required this.child});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0, 0.06, 0.9, 1],
      ).createShader(rect),
      child: child,
    );
  }
}

/// The bottom row of the player: lyrics, equalizer, audio output, queue.
class _PaneBar extends StatelessWidget {
  final _Pane pane;
  final VoidCallback onLyrics;
  final VoidCallback onEq;
  final VoidCallback onQueue;
  final VoidCallback onVideo;

  const _PaneBar({
    required this.pane,
    required this.onLyrics,
    required this.onEq,
    required this.onQueue,
    required this.onVideo,
  });

  @override
  Widget build(BuildContext context) {
    // Macchia: each control is a living little dark blob with the icon in
    // the track's colour; the open panel fills with the track's colour.
    // The name appears with the mouse over.
    // On a single row, always: in a narrow window the row
    // shrinks instead of wrapping and pushing the player down.
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerKey(
              icon: Icons.lyrics_rounded,
              label: 'Lyrics',
              active: pane == _Pane.lyrics,
              onTap: onLyrics,
            ),
            PlayerKey(
              icon: Icons.tune_rounded,
              label: 'Equalizer',
              onTap: onEq,
            ),
            PlayerKey(
              icon: Icons.smart_display_rounded,
              label: 'Watch video',
              onTap: onVideo,
            ),
            if (AirPlayButton.isSupported) const PlayerKey.airplay(),
            if (MiniPlayerWindow.isSupported)
              const PlayerKey(
                icon: Icons.picture_in_picture_alt_rounded,
                label: 'Mini',
                tooltip: 'Mini Player (⌥⌘M)',
                onTap: MiniPlayerWindow.toggle,
              ),
            PlayerKey(
              icon: Icons.queue_music_rounded,
              label: 'Queue',
              active: pane == _Pane.queue,
              onTap: onQueue,
            ),
          ],
        ),
      ),
    );
  }
}

/// A player toggle: a bare icon. When on, a faint circle in the track's
/// colour appears behind and the icon takes that colour; with the mouse
/// over, a barely-there halo says it can be pressed.
class _Toggle extends StatefulWidget {
  final IconData icon;
  final IconData? activeIcon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  /// While it prepares something (the karaoke backing): the circle fills
  /// with the track's colour, from the left, instead of a separate bar.
  final double? progress;

  const _Toggle({
    required this.icon,
    this.activeIcon,
    required this.tooltip,
    required this.active,
    required this.onTap,
    this.progress,
  });

  @override
  State<_Toggle> createState() => _ToggleState();
}

class _ToggleState extends State<_Toggle> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final accent = context.colors.accent;
    final active = widget.active;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        selected: active,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTapUp: (_) => setState(() => _down = false),
            onTap: widget.onTap,
            child: SpotMotionBuilder(
              builder: (context, _) => ProgressFill(
                progress: widget.progress,
                shape: const CircleBorder(),
                child: AnimatedScale(
                  scale: _down ? 0.88 : 1,
                  duration: AppMotion.fast,
                  child: AnimatedContainer(
                    duration: AppMotion.fast,
                    width: 40,
                    height: 40,
                    // Active: a living blob in the track's colour, like the
                    // section mark in the navigation. While it
                    // prepares, ProgressFill draws the solid background.
                    decoration: ShapeDecoration(
                      shape: SpotBorder(
                        seed: 'toggle-${widget.icon.codePoint}',
                        wobble: 0.8,
                        time: SpotMotion.of(context)?.value,
                        music: SpotMotion.musicOf(context),
                      ),
                      color: widget.progress != null
                          ? Colors.white.withValues(alpha: 0.06)
                          : active
                          ? accent.withValues(alpha: _hover ? 0.32 : 0.24)
                          : Colors.white.withValues(alpha: _hover ? 0.08 : 0),
                    ),
                    child: Icon(
                      active ? (widget.activeIcon ?? widget.icon) : widget.icon,
                      size: 22,
                      color: active
                          ? accent
                          : Colors.white.withValues(alpha: _hover ? 0.95 : 0.7),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SuggestedSection extends ConsumerWidget {
  final String videoId;
  final String artist;

  const _SuggestedSection({required this.videoId, required this.artist});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final suggestions = ref.watch(upNextProvider('$videoId|$artist'));

    return suggestions.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (tracks) {
        if (tracks.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(title: 'Suggested songs'),
            for (final t in tracks.take(6))
              TrackTile(
                track: t,
                onTap: () => ref.read(playerProvider.notifier).playTrack(t),
              ),
          ],
        );
      },
    );
  }
}

/// The "…" menu entries.
enum _More { shuffle, repeat, automix, radio, sleep, party }

/// The "…" button next to the heart: it opens the toggles menu.
///
/// Off it is a faint circle with the three dots, as in Apple Music. With
/// something on it stretches into a capsule that shows, small and in the
/// track's colour, the icons of what is active: shuffle or repeat
/// on change what will play next, and hiding them entirely in a menu
/// would make them a surprise. This way they are seen without needing five
/// buttons.
class _MoreButton extends ConsumerStatefulWidget {
  const _MoreButton();

  @override
  ConsumerState<_MoreButton> createState() => _MoreButtonState();
}

class _MoreButtonState extends ConsumerState<_MoreButton> {
  bool _hover = false;
  bool _down = false;

  /// How wide the menu is, roughly: it serves to align its right edge to
  /// the button instead of letting it go out to the right. If it is wrong,
  /// the menu still brings it back inside the screen.
  static const double _menuWidth = 250;

  @override
  Widget build(BuildContext context) {
    final (shuffle, repeat, automix) = ref.watch(
      playerProvider.select((s) => (s.shuffle, s.repeat, s.automix)),
    );
    final radio = ref.watch(radioProvider);
    final sleep = ref.watch(sleepTimerProvider) != null;
    final accent = context.colors.accent;
    final on = <(IconData, String)>[
      if (shuffle) (Icons.shuffle_rounded, 'shuffle'),
      if (automix) (Icons.multitrack_audio_rounded, 'AutoMix'),
      if (radio) (Icons.all_inclusive_rounded, 'endless queue'),
      if (repeat != RepeatMode.off) (_repeatIcon(repeat), 'repeat'),
      if (sleep) (Icons.bedtime_rounded, 'sleep timer'),
    ];
    return Tooltip(
      message: 'More',
      child: Semantics(
        button: true,
        label: on.isEmpty
            ? 'More'
            : 'More, on: ${on.map((e) => e.$2).join(', ')}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTapUp: (_) => setState(() => _down = false),
            onTap: _open,
            // A margin around: the circle is small, but it can be grabbed without
            // aiming, like the other 40 buttons.
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: AnimatedScale(
                scale: _down ? 0.9 : 1,
                duration: AppMotion.fast,
                child: AnimatedSize(
                  duration: AppMotion.base,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.centerRight,
                  child: AnimatedContainer(
                    duration: AppMotion.fast,
                    height: 32,
                    padding: EdgeInsets.only(left: on.isEmpty ? 0 : 10),
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      // Macchia: the group has no background of its own, it
                      // sits on black like the other player icons; with the
                      // mouse over a light veil says it can be pressed.
                      color: Colors.white.withValues(alpha: _hover ? 0.1 : 0),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (icon, _) in on) ...[
                          Icon(icon, size: 15, color: accent),
                          const SizedBox(width: 5),
                        ],
                        SizedBox(
                          width: 32,
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 22,
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open() async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final player = ref.read(playerProvider);
    final radio = ref.read(radioProvider);
    final timer = ref.read(sleepTimerProvider);
    final left = timer?.minutesLeft(DateTime.now());
    // Under the button, with the right edge aligned to its own.
    final corner = box.localToGlobal(Offset(box.size.width, box.size.height));
    // Each entry says how it is now, with the same words the
    // buttons had in the tooltip: tapping it changes the state.
    final picked = await showGlassMenu<_More>(
      context: context,
      globalPosition: Offset(corner.dx - _menuWidth, corner.dy),
      items: [
        GlassMenuItem(
          value: _More.shuffle,
          icon: Icons.shuffle_rounded,
          label: player.shuffle ? 'Shuffle: on' : 'Shuffle: off',
        ),
        GlassMenuItem(
          value: _More.repeat,
          icon: _repeatIcon(player.repeat),
          label: switch (player.repeat) {
            RepeatMode.off => 'Repeat: off',
            RepeatMode.all => 'Repeat: whole queue',
            RepeatMode.one => 'Repeat: this song',
          },
        ),
        GlassMenuItem(
          value: _More.automix,
          icon: Icons.multitrack_audio_rounded,
          label: player.automix ? 'AutoMix: on' : 'AutoMix: off',
        ),
        GlassMenuItem(
          value: _More.radio,
          icon: Icons.all_inclusive_rounded,
          label: radio ? 'Endless queue: on' : 'Endless queue: off',
        ),
        GlassMenuItem(
          value: _More.sleep,
          icon: timer == null ? Icons.bedtime_outlined : Icons.bedtime_rounded,
          label: timer == null
              ? 'Sleep timer…'
              : timer.endOfTrack
              ? 'Sleep timer: end of song'
              : 'Sleep timer: $left min',
        ),
        GlassMenuItem(
          value: _More.party,
          icon: Icons.celebration_rounded,
          label: ref.read(partyProvider).running ? 'Party: on' : 'Party…',
        ),
      ],
    );
    if (!mounted || picked == null) return;
    final notifier = ref.read(playerProvider.notifier);
    switch (picked) {
      case _More.shuffle:
        notifier.toggleShuffle();
      case _More.repeat:
        notifier.toggleRepeat();
      case _More.automix:
        notifier.toggleAutomix();
      case _More.radio:
        ref.read(radioProvider.notifier).toggle();
      case _More.sleep:
        await _showSleepSheet(context, ref);
      case _More.party:
        await openParty(context);
    }
  }
}

/// The volume, under the play: the same bar as the progress, without the
/// head until it is touched and off at rest, so it does not steal
/// the scene from the controls. With the mouse over it thickens and lights up.
///
/// It only watches the volume: the player above is not rebuilt at every
/// step of the drag.
class _VolumeBar extends ConsumerStatefulWidget {
  const _VolumeBar();

  @override
  ConsumerState<_VolumeBar> createState() => _VolumeBarState();
}

class _VolumeBarState extends ConsumerState<_VolumeBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final volume = ref.watch(playerProvider.select((s) => s.volume));
    final value = (_dragging ?? volume).clamp(0.0, 100.0);
    final quiet = Colors.white.withValues(alpha: 0.6);
    final notifier = ref.read(playerProvider.notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Row(
        children: [
          Icon(
            value == 0 ? Icons.volume_mute_rounded : Icons.volume_down_rounded,
            size: 18,
            color: quiet,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SpotSlider(
                seed: 'volume',
                value: value,
                max: 100,
                headAtRest: false,
                // Off at rest, in the track's colour only while it
                // is touched: at full volume it was a second coloured bar
                // as long as the progress, and the two fought for
                // the eye. The one that matters is the track.
                idleColor: context.colors.accentMuted,
                label: (v) => '${v.round()}%',
                semanticLabel: 'Volume',
                // The volume changes while dragging, unlike
                // the progress: it is adjusted by ear.
                onChanged: (v) {
                  setState(() => _dragging = v);
                  notifier.setVolume(v);
                },
                onChangeEnd: (v) {
                  notifier.setVolume(v);
                  setState(() => _dragging = null);
                },
              ),
            ),
          ),
          Icon(Icons.volume_up_rounded, size: 18, color: quiet),
        ],
      ),
    );
  }
}

Future<void> _showSleepSheet(BuildContext context, WidgetRef ref) async {
  final timer = ref.read(sleepTimerProvider);
  final left = timer?.minutesLeft(DateTime.now());
  const options = [5, 15, 30, 45, 60];

  // Macchia: the times are big words to tap, in a row, not rows of
  // a list with a repeated stopwatch in front of each. The chosen one
  // has the track's colour and its little blob.
  await showGlassSheet<void>(
    context: context,
    builder: (sheet) {
      void close() => Navigator.of(sheet).pop();
      final notifier = ref.read(sleepTimerProvider.notifier);
      final colors = sheet.colors;

      Widget choice(String label, bool active, VoidCallback onTap) =>
          _SleepChoice(label: label, active: active, onTap: onTap);

      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          0,
          AppSpacing.gutter,
          AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sleep timer', style: sheet.texts.headlineMedium),
            const SizedBox(height: 2),
            Text(
              timer == null
                  ? 'The music stops on its own, fading out.'
                  : timer.endOfTrack
                  ? 'Stops at the end of this song.'
                  : 'Stops in $left min.',
              style: sheet.texts.titleMedium?.copyWith(
                color: colors.accentMuted,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.lg,
              runSpacing: AppSpacing.xs,
              children: [
                for (final m in options)
                  choice(
                    m == 60 ? '1 h' : '$m min',
                    timer != null &&
                        !timer.endOfTrack &&
                        left != null &&
                        left <= m &&
                        left >
                            (options.indexOf(m) == 0
                                ? 0
                                : options[options.indexOf(m) - 1]),
                    () {
                      notifier.setMinutes(m);
                      close();
                    },
                  ),
                choice('End of song', timer?.endOfTrack == true, () {
                  notifier.setEndOfTrack();
                  close();
                }),
              ],
            ),
            if (timer != null) ...[
              const SizedBox(height: AppSpacing.sm),
              TextButton.icon(
                onPressed: () {
                  notifier.cancel();
                  close();
                },
                style: TextButton.styleFrom(
                  foregroundColor: colors.danger,
                  textStyle: sheet.texts.titleMedium,
                  padding: EdgeInsets.zero,
                ),
                icon: const Icon(Icons.close_rounded, size: 20),
                label: const Text('Turn off timer'),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// A timer duration, as a big word.
class _SleepChoice extends StatefulWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _SleepChoice({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  State<_SleepChoice> createState() => _SleepChoiceState();
}

class _SleepChoiceState extends State<_SleepChoice> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final lit = widget.active || _hover;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.active) ...[
                SizedBox.square(
                  dimension: 11,
                  child: LiveSpotDot(color: colors.accent),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                widget.label,
                style: context.texts.headlineMedium?.copyWith(
                  fontSize: 32,
                  color: lit ? colors.accent : colors.textStrong,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
