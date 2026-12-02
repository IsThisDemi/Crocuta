import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../design/accent.dart';
import '../design/app_theme.dart';
import '../design/spot.dart';
import '../models/lyrics.dart';
import '../models/track.dart';
import '../providers.dart';
import '../services/app_window.dart';
import '../services/mix_info.dart';
import '../services/party.dart';
import '../widgets/spot_controls.dart';
import '../widgets/thumbnail.dart';
import '../widgets/track_tile.dart' show formatDuration;

/// Opens the party screen, and the party with it if it isn't on yet.
Future<void> openParty(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (_, _, _) => const PartyScreen(),
      transitionsBuilder: (_, anim, _, child) {
        final t = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(
            scale: Tween(begin: 1.04, end: 1.0).animate(t),
            child: child,
          ),
        );
      },
    ),
  );
}

/// The party, as a stage: made for a TV, a projector, a laptop open on the
/// table, seen from across the room.
///
/// Behind everything the cover's colours float as huge blurred blobs that
/// swell on the kick, like a visualizer. In front, the playing song as the
/// biggest thing in the room: its living blob with the satellites, the
/// title in giant letters, the line being sung, and who put it on. On the
/// side what comes next, with who chose it and when it starts, and the QR
/// to join, with the guests who already did. When a guest adds a song, the
/// room sees it.
///
/// The controls hide by themselves, with the pointer. Closing the screen
/// leaves the party on; "End party" closes the page for everyone.
class PartyScreen extends ConsumerStatefulWidget {
  const PartyScreen({super.key});

  @override
  ConsumerState<PartyScreen> createState() => _PartyScreenState();
}

class _PartyScreenState extends ConsumerState<PartyScreen> {
  bool _controls = true;
  Timer? _hide;
  bool _fullScreen = false;

  /// The last guest songs announced, newest last.
  final _toasts = <PartyRequest>[];

  @override
  void initState() {
    super.initState();
    if (!ref.read(partyProvider).running) {
      ref.read(partyProvider.notifier).start();
    }
    _wake();
    if (AppWindow.supportsFullScreen) {
      AppWindow.isFullScreen().then((on) {
        if (mounted) setState(() => _fullScreen = on);
      });
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  /// Shows the controls, and hides them again after a few still seconds.
  void _wake() {
    if (!_controls) setState(() => _controls = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  Future<void> _toggleFullScreen() async {
    final on = !_fullScreen;
    await AppWindow.setFullScreen(on);
    if (mounted) setState(() => _fullScreen = on);
  }

  void _announce(PartyRequest r) {
    setState(() => _toasts.add(r));
    Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _toasts.remove(r));
    });
  }

  @override
  Widget build(BuildContext context) {
    // A guest's new song: the room sees who added what.
    ref.listen(partyProvider.select((p) => p.requests), (before, now) {
      for (final e in now.entries) {
        if (before == null || !before.containsKey(e.key)) _announce(e.value);
      }
    });
    final party = ref.watch(partyProvider);
    final player = ref.watch(playerProvider);
    final now = player.current;
    final art = now?.thumbnailUrl ?? '';
    final palette = ref.watch(artworkPaletteProvider(art)).valueOrNull;
    final base =
        ref.watch(backdropColorProvider(art)).valueOrNull ??
        const Color(0xFF0B0B0B);
    final start = player.currentIndex + 1;
    final next = [
      for (var i = start; i < player.queue.length && i < start + 4; i++)
        player.queue[i],
    ];

    return AccentScope(
      artworkUrl: art,
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          body: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(context).maybePop(),
              const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullScreen,
            },
            child: Focus(
              autofocus: true,
              child: MouseRegion(
                cursor: _controls
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.none,
                onHover: (_) => _wake(),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _wake,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _Lava(
                          seed: art,
                          base: base,
                          colors: [...?palette?.swatches, ?palette?.vivid],
                        ),
                      ),
                      Positioned.fill(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final wide = box.maxWidth > box.maxHeight * 1.15;
                            if (now == null) {
                              return _Waiting(party: party, box: box);
                            }
                            return wide
                                ? _Stage(
                                    track: now,
                                    next: next,
                                    party: party,
                                    box: box,
                                  )
                                : _Portrait(
                                    track: now,
                                    next: next,
                                    party: party,
                                    box: box,
                                  );
                          },
                        ),
                      ),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SafeArea(
                          child: Center(
                            child: Column(
                              children: [
                                for (final r in _toasts)
                                  _Toast(key: ObjectKey(r), request: r),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          ignoring: !_controls,
                          child: AnimatedOpacity(
                            opacity: _controls ? 1 : 0,
                            duration: const Duration(milliseconds: 400),
                            child: _Controls(
                              party: party,
                              fullScreen: _fullScreen,
                              onFullScreen: AppWindow.supportsFullScreen
                                  ? _toggleFullScreen
                                  : null,
                            ),
                          ),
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
    );
  }
}

// ---------------------------------------------------------------------------
// Layouts

/// The stage on a wide screen: the song on the left, as big as the room
/// needs; what comes next and the QR on the right.
class _Stage extends StatelessWidget {
  final Track track;
  final List<Track> next;
  final PartyState party;
  final BoxConstraints box;

  const _Stage({
    required this.track,
    required this.next,
    required this.party,
    required this.box,
  });

  @override
  Widget build(BuildContext context) {
    // Everything is measured on the screen's height: the same composition
    // on a laptop and on a 65" TV.
    final u = box.maxHeight / 100;
    final side = math.min(box.maxWidth * 0.33, 62 * u);
    return Padding(
      padding: EdgeInsets.fromLTRB(7 * u, 9 * u, 5 * u, 6 * u),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Padding(
                  padding: EdgeInsets.only(right: 12 * u, bottom: 4 * u),
                  child: SpotCover(
                    url: track.thumbnailUrl,
                    size: 34 * u,
                    hiRes: true,
                  ),
                ),
                _Title(track: track, u: u),
                SizedBox(height: 2.5 * u),
                _LyricLine(track: track, u: u),
                SizedBox(height: 3 * u),
                _Progress(u: u, width: math.min(box.maxWidth * 0.5, 90 * u)),
              ],
            ),
          ),
          SizedBox(width: 4 * u),
          SizedBox(
            width: side,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _UpNext(tracks: next, party: party, u: u),
                ),
                SizedBox(height: 3 * u),
                _JoinCard(
                  party: party,
                  u: u,
                  qr: math.min(24 * u, side * 0.44),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The same, on a phone or a tablet held upright.
class _Portrait extends StatelessWidget {
  final Track track;
  final List<Track> next;
  final PartyState party;
  final BoxConstraints box;

  const _Portrait({
    required this.track,
    required this.next,
    required this.party,
    required this.box,
  });

  @override
  Widget build(BuildContext context) {
    final u = math.min(box.maxWidth / 56, box.maxHeight / 100);
    return SafeArea(
      child: ListView(
        padding: EdgeInsets.fromLTRB(6 * u, 12 * u, 6 * u, 6 * u),
        children: [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: 9 * u, bottom: 5 * u),
              child: SpotCover(
                url: track.thumbnailUrl,
                size: 30 * u,
                hiRes: true,
              ),
            ),
          ),
          _Title(track: track, u: u * 0.8),
          SizedBox(height: 2 * u),
          _LyricLine(track: track, u: u * 0.8),
          SizedBox(height: 3 * u),
          _Progress(u: u * 0.8, width: box.maxWidth),
          SizedBox(height: 5 * u),
          _JoinCard(party: party, u: u * 0.8, qr: 24 * u),
          SizedBox(height: 5 * u),
          _UpNext(tracks: next, party: party, u: u * 0.8),
        ],
      ),
    );
  }
}

/// Nothing playing yet: the QR is the whole point.
class _Waiting extends StatelessWidget {
  final PartyState party;
  final BoxConstraints box;

  const _Waiting({required this.party, required this.box});

  @override
  Widget build(BuildContext context) {
    final u = math.min(box.maxHeight / 100, box.maxWidth / 70);
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Scan to start the music',
              textAlign: TextAlign.center,
              style: context.texts.displayLarge?.copyWith(
                fontSize: 7 * u,
                height: 1,
              ),
            ),
            SizedBox(height: 5 * u),
            _JoinCard(party: party, u: u, qr: 38 * u, big: true),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The playing song

class _Title extends ConsumerWidget {
  final Track track;
  final double u;

  const _Title({required this.track, required this.u});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guest = ref.watch(
      partyProvider.select((p) => p.requests[track.id]?.guestName),
    );
    final colors = context.colors;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.15),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [...previous, ?current],
      ),
      child: Column(
        key: ValueKey(track.id),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            track.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.texts.displayLarge?.copyWith(
              fontSize: 9.5 * u,
              height: 0.98,
              letterSpacing: -0.03 * 9.5 * u,
            ),
          ),
          SizedBox(height: 1.2 * u),
          Row(
            children: [
              Flexible(
                child: Text(
                  track.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.headlineLarge?.copyWith(
                    fontSize: 4.2 * u,
                    color: colors.accent,
                  ),
                ),
              ),
              if (guest != null) ...[
                SizedBox(width: 2.5 * u),
                _GuestBadge(name: guest, u: u),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// "Added by" with the guest's blob.
class _GuestBadge extends StatelessWidget {
  final String name;
  final double u;

  const _GuestBadge({required this.name, required this.u});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(0.8 * u, 0.6 * u, 2 * u, 0.6 * u),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10 * u),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _GuestBlob(name: name, size: 3.6 * u),
          SizedBox(width: 1.2 * u),
          Text(
            'added by $name',
            style: context.texts.titleMedium?.copyWith(fontSize: 2.3 * u),
          ),
        ],
      ),
    );
  }
}

/// The line being sung, large, and the next one fading in under it: the
/// room sings along.
class _LyricLine extends ConsumerWidget {
  final Track track;
  final double u;

  const _LyricLine({required this.track, required this.u});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lyrics = ref
        .watch(lyricsProvider('${track.title}|${track.author}'))
        .valueOrNull;
    final lines = lyrics?.lines ?? const <LyricsLine>[];
    if (lines.isEmpty) return SizedBox(height: 9 * u);
    final pos = ref.watch(playerProvider.select((s) => s.position));
    var i = -1;
    for (var k = 0; k < lines.length; k++) {
      if (lines[k].time <= pos) i = k;
    }
    String text(int k) => k >= 0 && k < lines.length ? lines[k].text : '';
    final colors = context.colors;
    return SizedBox(
      height: 9 * u,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.3),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topLeft,
          children: [...previous, ?current],
        ),
        child: Column(
          key: ValueKey('${track.id}#$i'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text(i),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.headlineLarge?.copyWith(
                fontSize: 4.4 * u,
                color: colors.textStrong,
              ),
            ),
            SizedBox(height: 0.6 * u),
            Text(
              text(i + 1),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.headlineSmall?.copyWith(
                fontSize: 3 * u,
                color: Colors.white.withValues(alpha: 0.32),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the song is, and, during an AutoMix, into what it's flowing.
class _Progress extends ConsumerWidget {
  final double u;
  final double width;

  const _Progress({required this.u, required this.width});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(playerProvider.select((s) => s.position));
    final dur = ref.watch(playerProvider.select((s) => s.duration));
    final mix = ref.watch(mixInfoProvider);
    final colors = context.colors;
    final f = dur.inMilliseconds <= 0
        ? 0.0
        : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
    final label = context.texts.titleMedium?.copyWith(
      fontSize: 2.1 * u,
      color: colors.textMuted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(u),
            child: SizedBox(
              height: 0.7 * u,
              child: Stack(
                children: [
                  Container(color: Colors.white.withValues(alpha: 0.14)),
                  FractionallySizedBox(
                    widthFactor: f,
                    child: Container(color: colors.accent),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: 1 * u),
          Row(
            children: [
              Text(formatDuration(pos), style: label),
              const Spacer(),
              if (mix != null)
                Flexible(
                  flex: 8,
                  child: Text(
                    'Mixing into ${mix.to.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: label?.copyWith(color: colors.accent),
                  ),
                )
              else
                Text('-${formatDuration(dur - pos)}', style: label),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The side

class _UpNext extends ConsumerWidget {
  final List<Track> tracks;
  final PartyState party;
  final double u;

  const _UpNext({required this.tracks, required this.party, required this.u});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    if (tracks.isEmpty) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(
          'Nothing up next.\nScan the code and add a song.',
          style: context.texts.headlineSmall?.copyWith(
            fontSize: 3 * u,
            color: colors.textMuted,
          ),
        ),
      );
    }
    final s = ref.watch(playerProvider);
    final left = s.duration - s.position;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Up next',
          style: context.texts.titleMedium?.copyWith(
            fontSize: 2.2 * u,
            color: colors.textMuted,
            letterSpacing: 0.1 * u,
          ),
        ),
        SizedBox(height: 1.6 * u),
        _NextRow(
          track: tracks.first,
          guest: party.requests[tracks.first.id]?.guestName,
          u: u,
          big: true,
          when: left > Duration.zero && left < const Duration(minutes: 30)
              ? 'in ${formatDuration(left)}'
              : null,
        ),
        for (final t in tracks.skip(1))
          _NextRow(track: t, guest: party.requests[t.id]?.guestName, u: u),
      ],
    );
  }
}

class _NextRow extends StatelessWidget {
  final Track track;
  final String? guest;
  final double u;
  final bool big;
  final String? when;

  const _NextRow({
    required this.track,
    required this.guest,
    required this.u,
    this.big = false,
    this.when,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = (big ? 11 : 6.5) * u;
    return Padding(
      padding: EdgeInsets.only(bottom: (big ? 2.6 : 1.4) * u),
      child: Row(
        children: [
          SizedBox.square(
            dimension: size,
            child: SpotThumbnail(
              url: track.thumbnailUrl,
              wobble: big ? 0.9 : 0.6,
            ),
          ),
          SizedBox(width: 1.8 * u),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.headlineSmall?.copyWith(
                    fontSize: (big ? 3.2 : 2.3) * u,
                  ),
                ),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: track.author),
                      if (guest != null)
                        TextSpan(
                          text: '  ·  $guest',
                          style: TextStyle(
                            color: colors.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.titleMedium?.copyWith(
                    fontSize: (big ? 2.2 : 1.8) * u,
                    color: colors.textMuted,
                  ),
                ),
                if (when != null)
                  Text(
                    when!,
                    style: context.texts.titleMedium?.copyWith(
                      fontSize: 1.9 * u,
                      color: colors.accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The QR on a glass card, with who already joined.
class _JoinCard extends ConsumerWidget {
  final PartyState party;
  final double u;
  final double qr;
  final bool big;

  const _JoinCard({
    required this.party,
    required this.u,
    required this.qr,
    this.big = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final url = party.url;
    final guests = party.guests.values.toList();
    final text = Column(
      crossAxisAlignment: big
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          url == null ? (party.error ?? 'Starting…') : 'Add your songs',
          textAlign: big ? TextAlign.center : TextAlign.start,
          style: context.texts.headlineMedium?.copyWith(
            fontSize: (big ? 4 : 3) * u,
            height: 1.05,
          ),
        ),
        SizedBox(height: 0.8 * u),
        Text(
          'Scan with your phone camera.\nSame Wi-Fi, no app needed.',
          textAlign: big ? TextAlign.center : TextAlign.start,
          style: context.texts.bodyLarge?.copyWith(
            fontSize: 1.8 * u,
            color: colors.textMuted,
            height: 1.35,
          ),
        ),
        if (guests.isNotEmpty) ...[
          SizedBox(height: 1.6 * u),
          _Guests(names: guests, u: u),
        ],
        if (party.otherAddresses)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: colors.textFaint,
              padding: EdgeInsets.zero,
              textStyle: TextStyle(fontSize: 1.6 * u),
            ),
            onPressed: ref.read(partyProvider.notifier).nextAddress,
            child: const Text('Not opening? Try another address'),
          ),
      ],
    );
    final code = url == null
        ? SizedBox.square(dimension: qr)
        : PartyQr(data: url, size: qr);
    return Container(
      padding: EdgeInsets.all(2.2 * u),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.32),
        borderRadius: BorderRadius.circular(3.5 * u),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: big
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                code,
                SizedBox(height: 2.5 * u),
                text,
              ],
            )
          : Row(
              children: [
                code,
                SizedBox(width: 2.2 * u),
                Expanded(child: text),
              ],
            ),
    );
  }
}

/// The guests who joined, as a row of little blobs with their initials.
class _Guests extends StatelessWidget {
  final List<String> names;
  final double u;

  const _Guests({required this.names, required this.u});

  @override
  Widget build(BuildContext context) {
    const shown = 7;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final n in names.take(shown))
          Padding(
            padding: EdgeInsets.only(right: 0.5 * u),
            child: Tooltip(
              message: n,
              child: _GuestBlob(name: n, size: 4.2 * u),
            ),
          ),
        if (names.length > shown)
          Text(
            '+${names.length - shown}',
            style: context.texts.titleMedium?.copyWith(fontSize: 1.9 * u),
          ),
      ],
    );
  }
}

/// A guest as a blob in a colour of their own, with their initial.
class _GuestBlob extends StatelessWidget {
  final String name;
  final double size;

  const _GuestBlob({required this.name, required this.size});

  @override
  Widget build(BuildContext context) {
    final hue = (spotSeed(name) % 360).toDouble();
    final color = HSLColor.fromAHSL(1, hue, 0.62, 0.66).toColor();
    return SpotMotionBuilder(
      builder: (context, t) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: color,
          shape: SpotBorder(
            seed: 'guest:$name',
            wobble: 0.8,
            time: t,
            swell: false,
          ),
        ),
        child: Text(
          name.characters.first.toUpperCase(),
          style: TextStyle(
            fontFamily: 'Outfit',
            fontWeight: FontWeight.w800,
            fontSize: size * 0.46,
            color: Colors.black.withValues(alpha: 0.8),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Around

/// "Anna added Levels", sliding in at the top for a few seconds.
class _Toast extends StatelessWidget {
  final PartyRequest request;

  const _Toast({super.key, required this.request});

  @override
  Widget build(BuildContext context) {
    final u = MediaQuery.sizeOf(context).height / 100;
    final scale = u.clamp(5.0, 14.0);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutBack,
      builder: (context, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1 - v) * -3 * scale),
          child: child,
        ),
      ),
      child: Container(
        margin: EdgeInsets.only(top: 1.6 * scale),
        padding: EdgeInsets.fromLTRB(
          1 * scale,
          1 * scale,
          2.4 * scale,
          1 * scale,
        ),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(5 * scale),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 5 * scale,
              child: SpotThumbnail(url: request.track.thumbnailUrl),
            ),
            SizedBox(width: 1.4 * scale),
            _GuestBlob(name: request.guestName, size: 3.4 * scale),
            SizedBox(width: 1 * scale),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: request.guestName,
                    style: TextStyle(color: context.colors.accent),
                  ),
                  const TextSpan(text: ' added '),
                  TextSpan(
                    text: request.track.title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              style: context.texts.titleLarge?.copyWith(fontSize: 2.4 * scale),
            ),
          ],
        ),
      ),
    );
  }
}

class _Controls extends ConsumerWidget {
  final PartyState party;
  final bool fullScreen;
  final VoidCallback? onFullScreen;

  const _Controls({
    required this.party,
    required this.fullScreen,
    required this.onFullScreen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fg = context.colors.textStrong;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close (the party stays on)',
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
              color: fg,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const Spacer(),
            if (onFullScreen != null)
              IconButton(
                tooltip: fullScreen
                    ? 'Exit full screen (F)'
                    : 'Full screen (F)',
                icon: Icon(
                  fullScreen
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  size: 28,
                ),
                color: fg,
                onPressed: onFullScreen,
              ),
            if (party.running)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: fg),
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('End party'),
                onPressed: () async {
                  await ref.read(partyProvider.notifier).stop();
                  if (fullScreen) await AppWindow.setFullScreen(false);
                  if (context.mounted) Navigator.of(context).maybePop();
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// The cover's colours as huge blurred blobs drifting behind everything,
/// swelling on the kick and swaying faster when the music is full: the
/// room's light show.
class _Lava extends StatelessWidget {
  final String seed;
  final Color base;
  final List<Color> colors;

  const _Lava({required this.seed, required this.base, required this.colors});

  @override
  Widget build(BuildContext context) {
    final palette = colors.isEmpty ? [context.colors.accent] : colors;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 1500),
          color: Color.lerp(base, Colors.black, 0.35),
          child: ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: h * 0.08,
                sigmaY: h * 0.08,
                tileMode: TileMode.decal,
              ),
              child: SpotMotionBuilder(
                builder: (context, t) {
                  final music = SpotMotion.musicOf(context);
                  final time = t ?? 0;
                  return Stack(
                    children: [
                      for (var i = 0; i < 6; i++)
                        _lavaBlob(i, palette, w, h, time, music),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _lavaBlob(
    int i,
    List<Color> palette,
    double w,
    double h,
    double t,
    SpotMusic music,
  ) {
    final rnd = SpotRandom(spotSeed('lava$i'));
    final size = h * (0.55 + rnd.nextDouble() * 0.45);
    final cx = rnd.nextDouble(), cy = rnd.nextDouble();
    final sx = 0.04 + rnd.nextDouble() * 0.05;
    final sy = 0.03 + rnd.nextDouble() * 0.05;
    final ph = rnd.nextDouble() * 2 * math.pi;
    final x = w * (cx + 0.22 * math.sin(t * sx * 2 + ph)) - size / 2;
    final y = h * (cy + 0.2 * math.cos(t * sy * 2 + ph * 1.3)) - size / 2;
    final swell = 1 + 0.12 * music.pulse.clamp(0.0, 2.0);
    return Positioned(
      left: x,
      top: y,
      width: size,
      height: size,
      child: Transform.scale(
        scale: swell,
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: palette[i % palette.length]),
          duration: const Duration(milliseconds: 1500),
          builder: (_, c, _) => DecoratedBox(
            decoration: ShapeDecoration(
              color: (c ?? palette.first).withValues(alpha: 0.55),
              shape: SpotBorder(
                seed: '$seed#lava$i',
                wobble: 1,
                time: t * 0.6,
                music: music,
                swell: false,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A QR code, dark on a light card with rounded modules: the classic
/// contrast every phone camera reads at a glance, softened to sit next to
/// the blobs.
class PartyQr extends StatelessWidget {
  final String data;
  final double size;

  const PartyQr({super.key, required this.data, required this.size});

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
      QrCode(
        payload: QrPayload.fromString(data),
        errorCorrectLevel: QrErrorCorrectLevel.medium,
      ),
    );
    return Semantics(
      image: true,
      label: 'QR code to join the party',
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.06),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F3EF),
          borderRadius: BorderRadius.circular(size * 0.08),
        ),
        child: CustomPaint(painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;

  _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount;
    final cell = size.width / n;
    final paint = Paint()..color = const Color(0xFF0B0B0B);
    final radius = Radius.circular(cell * 0.3);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (!image.isDark(y, x)) continue;
        // A hair larger than the cell, so neighbours touch and the finder
        // squares stay solid.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5),
            radius,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
