import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../services/subject_lift.dart';

/// The subject of a cover above its blotch: the raised
/// covers.
///
/// Inside the blotch the whole photo stays; above it, uncropped, only the
/// subject (see [SubjectLift]), slightly lifted, with its shadow.
/// Where it comes out of the blotch — the head beyond a lobe — you can see
/// it's in front. It breathes with the blotches and on bass hits it comes
/// forward, so the depth is felt even when still.
///
/// At the photo's edges the subject fades, more at the bottom: the straight
/// cut of the image, outside the blotch, must not be seen. It goes above
/// the blotch, as big as it, with the same [alignment] as the photo inside
/// (BoxFit.cover).
class LiftedSubject extends ConsumerWidget {
  final String url;
  final Alignment alignment;

  const LiftedSubject({
    super.key,
    required this.url,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = ref.watch(subjectProvider(url)).valueOrNull;
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: AppMotion.slow,
        child: file == null
            ? const SizedBox.expand(key: ValueKey('flat'))
            : _Layer(
                key: ValueKey(file.path),
                file: file,
                alignment: alignment,
              ),
      ),
    );
  }
}

/// The subject ready to draw, computed only once: faded at the edges, and
/// its blurred shadow. Each frame there remain two images to draw shifted
/// by a few pixels — no masks or blurs redone 60 times a second.
class _Layer extends StatefulWidget {
  final File file;
  final Alignment alignment;

  const _Layer({super.key, required this.file, required this.alignment});

  @override
  State<_Layer> createState() => _LayerState();
}

class _LayerState extends State<_Layer> {
  ui.Image? _subject;
  ui.Image? _shadow;

  @override
  void initState() {
    super.initState();
    _bake();
  }

  Future<void> _bake() async {
    try {
      final codec = await ui.instantiateImageCodec(
        await widget.file.readAsBytes(),
      );
      final src = (await codec.getNextFrame()).image;
      codec.dispose();
      final w = src.width, h = src.height;
      final rect = Offset.zero & Size(w.toDouble(), h.toDouble());
      ui.Image draw(void Function(Canvas c) paint) {
        final recorder = ui.PictureRecorder();
        paint(Canvas(recorder, rect));
        final picture = recorder.endRecording();
        final image = picture.toImageSync(w, h);
        picture.dispose();
        return image;
      }

      // Faded at the edges: little at the sides and top, more at the bottom,
      // where a person is cut off by the photo.
      final subject = draw((c) {
        c.saveLayer(rect, Paint());
        c.drawImage(src, Offset.zero, Paint());
        for (final g in [_vertical, _horizontal]) {
          c.drawRect(
            rect,
            Paint()
              ..blendMode = BlendMode.dstIn
              ..shader = g.createShader(rect),
          );
        }
        c.restore();
      });
      final shadow = draw((c) {
        c.drawImage(
          subject,
          Offset.zero,
          Paint()
            ..colorFilter = ColorFilter.mode(
              Colors.black.withValues(alpha: 0.5),
              BlendMode.srcIn,
            )
            ..imageFilter = ui.ImageFilter.blur(
              sigmaX: w * 0.018,
              sigmaY: w * 0.018,
            ),
        );
      });
      src.dispose();
      if (!mounted) {
        subject.dispose();
        shadow.dispose();
        return;
      }
      setState(() {
        _subject = subject;
        _shadow = shadow;
      });
    } catch (e) {
      debugPrint('relief: image not read ($e)');
    }
  }

  static const _vertical = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Colors.transparent,
      Colors.white,
      Colors.white,
      Colors.transparent,
    ],
    stops: [0, 0.04, 0.62, 0.96],
  );

  static const _horizontal = LinearGradient(
    colors: [
      Colors.transparent,
      Colors.white,
      Colors.white,
      Colors.transparent,
    ],
    stops: [0, 0.05, 0.95, 1],
  );

  @override
  void dispose() {
    _subject?.dispose();
    _shadow?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final subject = _subject, shadow = _shadow;
    if (subject == null || shadow == null) return const SizedBox.expand();
    return CustomPaint(
      size: Size.infinite,
      painter: _LiftPainter(
        subject: subject,
        shadow: shadow,
        alignment: widget.alignment,
        time: SpotMotion.of(context),
        music: SpotMotion.musicListenableOf(context),
      ),
    );
  }
}

class _LiftPainter extends CustomPainter {
  final ui.Image subject;
  final ui.Image shadow;
  final Alignment alignment;
  final ValueListenable<double>? time;
  final ValueListenable<SpotMusic>? music;

  _LiftPainter({
    required this.subject,
    required this.shadow,
    required this.alignment,
    required this.time,
    required this.music,
  }) : super(repaint: Listenable.merge([time, music]));

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final side = math.min(size.width, size.height);
    final t = time?.value;
    final bass = (music?.value ?? silentMusic).pulse.clamp(0.0, 2.0);
    // The shadow, still where the photo is: the lifted subject leaves it
    // beneath itself.
    paintImage(
      canvas: canvas,
      rect: rect,
      image: shadow,
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
    );
    // Barely lifted and barely moved: a millimeter, no more. With a large
    // shift, or letting it grow, the photo below would show its subject
    // next to the lifted one (a second profile). On bass hits it comes
    // forward slightly, from its center.
    final dx = t == null ? 0.0 : math.sin(t * 0.45) * side * 0.002;
    final dy =
        -side * 0.006 -
        side * 0.003 * bass +
        (t == null ? 0.0 : math.cos(t * 0.38) * side * 0.0015);
    final scale = 1 + 0.008 * bass;
    final pivot = Offset(size.width / 2, size.height / 2);
    canvas
      ..save()
      ..translate(dx + pivot.dx, dy + pivot.dy)
      ..scale(scale)
      ..translate(-pivot.dx, -pivot.dy);
    paintImage(
      canvas: canvas,
      rect: rect,
      image: subject,
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: FilterQuality.high,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LiftPainter old) =>
      old.subject != subject ||
      old.shadow != shadow ||
      old.alignment != alignment ||
      old.time != time ||
      old.music != music;
}
