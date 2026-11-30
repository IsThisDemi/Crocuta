import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../services/subject_lift.dart';

/// Il soggetto di una copertina sopra la sua macchia: le copertine in
/// rilievo.
///
/// Dentro la macchia resta la foto intera; sopra, non ritagliato, il solo
/// soggetto (vedi [SubjectLift]), appena sollevato, con la sua ombra.
/// Dove esce dalla macchia — la testa oltre un lobo — si vede
/// che sta davanti. Respira con le macchie e sui colpi di basso si fa
/// avanti, quindi la profondita' si sente anche da ferma.
///
/// Ai bordi della foto il soggetto sfuma, in basso di piu': il taglio
/// dritto dell'immagine, fuori dalla macchia, non si deve vedere. Va messo
/// sopra la macchia, grande quanto lei, con lo stesso [alignment] della
/// foto dentro (BoxFit.cover).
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

/// Il soggetto pronto da disegnare, calcolato una volta sola: sfumato ai
/// bordi, e la sua ombra sfocata. A ogni fotogramma restano due immagini da
/// disegnare spostate di qualche pixel — niente maschere ne' sfocature
/// rifatte 60 volte al secondo.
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

      // Sfumato ai bordi: poco ai lati e in cima, di piu' in basso, dove
      // una persona e' tagliata dalla foto.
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
      debugPrint('rilievo: immagine non letta ($e)');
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
    // L'ombra, ferma dove sta la foto: il soggetto sollevato la lascia
    // sotto di se'.
    paintImage(
      canvas: canvas,
      rect: rect,
      image: shadow,
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
    );
    // Appena sollevato e appena mosso: un millimetro, non di piu'. Con uno
    // spostamento grande, o facendolo crescere, la foto sotto lascia
    // vedere il suo soggetto accanto a quello sollevato (un secondo
    // profilo). Sui colpi di basso si fa avanti di poco, dal suo centro.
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
