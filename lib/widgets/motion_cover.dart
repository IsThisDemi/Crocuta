import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import '../design/app_theme.dart';
import '../models/track.dart';
import '../providers.dart';
import '../services/stream_proxy.dart';

/// The animated cover: a stretch of the music video, muted and looping, over
/// the still cover.
///
/// Like Spotify's Canvas and Apple Music's animated covers, but from the
/// real music video, which YouTube has for almost every track. A twelve-second
/// stretch taken from a third of the way into the video, where usually the
/// spoken intro is already over: looping, it is an atmosphere, not a video
/// to follow — for that there is the Video button. It appears with a fade
/// only when the first frame is ready: until then, and if the track has no
/// music video, [cover] stays.
class MotionCover extends ConsumerStatefulWidget {
  final Track track;
  final Widget cover;

  /// The music video is visible (true) or not: the player removes the emboss,
  /// which belongs to the still cover and would not fall right on the video.
  final ValueChanged<bool>? onVideo;

  const MotionCover({
    super.key,
    required this.track,
    required this.cover,
    this.onVideo,
  });

  @override
  ConsumerState<MotionCover> createState() => _MotionCoverState();
}

class _MotionCoverState extends ConsumerState<MotionCover>
    with WidgetsBindingObserver {
  mk.Player? _player;
  VideoController? _controller;
  bool _ready = false;
  int _token = 0;
  bool _reported = false;

  /// Tells whoever listens after the frame: it can happen while the tree
  /// is being built, and the listener redraws.
  void _report(bool showing) {
    if (_reported == showing) return;
    _reported = showing;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onVideo?.call(showing);
    });
  }

  /// From where in the video, and how long the looping stretch lasts.
  static const _from = 0.33;
  static const _loop = Duration(seconds: 12);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(MotionCover old) {
    super.didUpdateWidget(old);
    if (old.track.id != widget.track.id) {
      _stop();
      unawaited(_load());
    }
  }

  /// In the background a video nobody sees is not decoded.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final p = _player;
    if (p == null) return;
    unawaited(state == AppLifecycleState.resumed ? p.play() : p.pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop() {
    _token++;
    final p = _player;
    _player = null;
    _controller = null;
    if (mounted && _ready) setState(() => _ready = false);
    _ready = false;
    _report(false);
    if (p != null) unawaited(p.dispose());
  }

  Future<void> _load() async {
    if (!ref.read(motionCoverProvider)) return;
    // No network in tests.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    final token = ++_token;
    bool stale() => !mounted || token != _token;
    try {
      final service = ref.read(youtubeServiceProvider);
      final videoId = await service.musicVideoFor(widget.track);
      if (videoId == null || stale()) return;
      final stream = await service.resolveVideo(videoId);
      if (stream == null || stale()) return;
      final proxy = ref.read(streamProxyProvider);
      if (!proxy.isRunning) await proxy.start();
      final url = stream.isHls
          ? stream.url
          : proxy.proxiedUrl(
              stream.url,
              userAgent: stream.userAgent,
              refresh: () async {
                final again = await service.resolveVideo(videoId);
                return again == null
                    ? null
                    : ProxiedStreamSource(
                        again.url,
                        userAgent: again.userAgent,
                      );
              },
            );
      if (stale()) return;

      final player = mk.Player();
      final controller = VideoController(player);
      final native = player.platform;
      if (native is mk.NativePlayer) {
        // Truly muted: no audio track, not just volume at zero, so
        // it does not even open an audio output next to the track's.
        await native.setProperty('aid', 'no');
        await native.setProperty('loop-file', 'inf');
      }
      await player.setVolume(0);
      _player = player;
      _controller = controller;
      await player.open(mk.Media(url), play: false);
      // The stretch: from a third of the video, twelve seconds.
      final length = await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15));
      if (stale()) return;
      final start = length * _from;
      if (native is mk.NativePlayer) {
        final a = start.inMilliseconds / 1000;
        final b = (start + _loop).inMilliseconds / 1000;
        await native.setProperty('ab-loop-a', a.toStringAsFixed(2));
        await native.setProperty('ab-loop-b', b.toStringAsFixed(2));
      }
      await player.seek(start);
      await player.play();
      await controller.waitUntilFirstFrameRendered;
      if (stale()) return;
      setState(() => _ready = true);
      _report(true);
    } catch (e) {
      debugPrint('animated cover: none ($e)');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Turned off from the menu: the video goes, the cover stays.
    ref.listen<bool>(motionCoverProvider, (_, on) {
      if (on) {
        unawaited(_load());
      } else {
        _stop();
      }
    });
    final controller = _controller;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.cover,
        if (controller != null)
          AnimatedOpacity(
            duration: AppMotion.slow,
            opacity: _ready ? 1 : 0,
            child: Video(
              controller: controller,
              fit: BoxFit.cover,
              controls: NoVideoControls,
              // On Linux the frames arrive with full colour but the alpha
              // almost at zero: over the cover they added up, as with
              // transparency. Over black the video stays, opaque.
              fill: Platform.isLinux ? Colors.black : Colors.transparent,
            ),
          ),
      ],
    );
  }
}
