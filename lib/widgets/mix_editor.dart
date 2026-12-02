import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/accent.dart';
import '../design/app_theme.dart';
import '../models/track.dart';
import '../providers.dart';
import '../services/automix.dart';
import '../services/beat_analysis.dart';
import '../services/mix_choice.dart';
import '../services/waveform.dart';
import 'glass_surfaces.dart';
import 'track_tile.dart' show formatDuration;

/// Whether lists show the transition between each song and the next: the
/// queue and the song collections share it.
final mixTransitionsShownProvider =
    NotifierProvider<MixTransitionsShownController, bool>(
      MixTransitionsShownController.new,
    );

class MixTransitionsShownController extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

/// The transition between two songs in a list, as a small line between
/// their rows: "Auto", or the style set by hand. Tapped, it opens the mix
/// editor.
class MixTransitionChip extends ConsumerWidget {
  final Track out;
  final Track incoming;

  /// How far from the left edge it starts, to sit under the titles.
  final double indent;

  const MixTransitionChip({
    super.key,
    required this.out,
    required this.incoming,
    this.indent = AppSpacing.gutter,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice =
        ref.watch(mixChoicesProvider)[mixPairKey(out.id, incoming.id)] ??
        MixChoice.auto;
    final colors = context.colors;
    final sameAlbum = out.albumId != null && out.albumId == incoming.albumId;
    final label = choiceLabel(choice, sameAlbum: sameAlbum);
    final custom = !choice.isAuto;
    final fg = custom ? colors.accent : colors.textFaint;
    return Semantics(
      button: true,
      label: 'Transition to ${incoming.title}: $label',
      child: InkWell(
        onTap: () => showMixEditor(context, out: out, incoming: incoming),
        child: Padding(
          padding: EdgeInsets.fromLTRB(indent, 2, AppSpacing.gutter, 2),
          child: Row(
            children: [
              Icon(Icons.swap_vert_rounded, size: 16, color: fg),
              const SizedBox(width: AppSpacing.xxs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: custom ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What the chip says for [choice].
  static String choiceLabel(MixChoice choice, {bool sameAlbum = false}) {
    if (choice.isAuto) return sameAlbum ? 'No mix · same album' : 'Auto';
    final parts = [
      if (choice.kind case final k?) mixKindLabel(k) else 'Auto style',
      if (choice.bars case final b?) '$b bars',
      if (choice.outStart != null || choice.inStart != null) 'custom timing',
    ];
    return parts.join(' · ');
  }
}

/// Opens the editor of the transition from [out] to [incoming].
Future<void> showMixEditor(
  BuildContext context, {
  required Track out,
  required Track incoming,
}) {
  return showGlassSheet<void>(
    context: context,
    builder: (_) => AccentScope(
      artworkUrl: incoming.thumbnailUrl,
      child: MixEditor(out: out, incoming: incoming),
    ),
  );
}

/// The mix editor: the end of one song over the start of the next, as two
/// waves on their beat grids. Each wave slides sideways to move where the
/// song leaves or enters, always on a bar; above, the style and how many
/// bars it lasts. Every change is saved at once, for that pair of songs,
/// wherever they meet: a playlist, the queue, the radio.
///
/// It's AutoMix that plays it: what you pick here replaces only what it
/// would have decided, and the rest (tempo, key, vocals, levels) it still
/// works out on its own. Nothing here can make a song louder.
class MixEditor extends ConsumerStatefulWidget {
  final Track out;
  final Track incoming;

  /// The pair already analysed, for tests; the player analyses it
  /// otherwise.
  final MixPair? pair;

  const MixEditor({
    super.key,
    required this.out,
    required this.incoming,
    this.pair,
  });

  @override
  ConsumerState<MixEditor> createState() => _MixEditorState();
}

class _MixEditorState extends ConsumerState<MixEditor> {
  late final Future<MixPair?> _pair;
  late MixChoice _choice;

  /// The plan for [_choice] and AutoMix's own, made again only when the
  /// choice changes: planning reads both songs' phrases.
  MixChoice? _plannedFor;
  BeatMixPlan? _plan;
  BeatMixPlan? _auto;

  @override
  void initState() {
    super.initState();
    _choice = ref
        .read(mixChoicesProvider.notifier)
        .of(widget.out.id, widget.incoming.id);
    _pair = widget.pair != null
        ? Future.value(widget.pair)
        : ref
              .read(playerProvider.notifier)
              .inspectMix(widget.out, widget.incoming);
  }

  void _update(MixChoice choice) {
    setState(() => _choice = choice);
    ref
        .read(mixChoicesProvider.notifier)
        .set(widget.out.id, widget.incoming.id, choice);
  }

  void _replan(MixPair pair) {
    if (_plannedFor == _choice && _plannedFor != null) return;
    _auto ??= pair.plan(MixChoice.auto);
    _plan = _choice.isAuto ? _auto : pair.plan(_choice);
    _plannedFor = _choice;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Transition', style: context.texts.headlineMedium),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '${widget.out.title}  →  ${widget.incoming.title}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.texts.titleSmall?.copyWith(
              color: colors.accentMuted,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          FutureBuilder<MixPair?>(
            future: _pair,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const _Waiting();
              }
              final pair = snap.data;
              if (pair == null) {
                return const _Message(
                  icon: Icons.cloud_off_rounded,
                  text:
                      'These songs could not be analyzed. Check the '
                      'connection and try again.',
                );
              }
              _replan(pair);
              return _body(pair);
            },
          ),
        ],
      ),
    );
  }

  Widget _body(MixPair pair) {
    final colors = context.colors;
    final plan = _plan;
    final automix = ref.watch(playerProvider.select((s) => s.automix));
    final previewing =
        ref.watch(_previewingProvider) ==
        mixPairKey(pair.out.id, pair.incoming.id);
    final noMix = pair.sameAlbum && _choice.isAuto;
    final unmatched =
        plan != null && (plan.kind == MixKind.cut || plan.kind == MixKind.fade);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (plan == null || noMix)
          _Message(
            icon: Icons.music_note_rounded,
            text: noMix
                ? 'Songs from the same album follow each other without a '
                      'mix. Pick a style to mix them anyway.'
                : 'AutoMix found no way to mix these two songs.',
          )
        else
          _Timeline(
            pair: pair,
            plan: plan,
            previewing: previewing,
            onMoveOut: (to) => _update(_choice.copyWith(outStart: () => to)),
            onMoveIn: (to) => _update(_choice.copyWith(inStart: () => to)),
          ),
        const SizedBox(height: AppSpacing.xs),
        _TrackFacts(pair: pair, plan: noMix ? null : plan),
        const SizedBox(height: AppSpacing.md),
        _Label('Style'),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            _Pill(
              label: _choice.kind == null && _auto != null && !noMix
                  ? 'Auto · ${mixKindLabel(_auto!.kind)}'
                  : 'Auto',
              selected: _choice.kind == null,
              onTap: () => _update(_choice.copyWith(kind: () => null)),
            ),
            for (final k in mixKindChoices)
              _Pill(
                label: mixKindLabel(k),
                selected: _choice.kind == k,
                onTap: () => _update(_choice.copyWith(kind: () => k)),
              ),
          ],
        ),
        if (plan != null && !noMix) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            mixKindHint(plan.kind),
            style: context.texts.bodySmall?.copyWith(color: colors.textMuted),
          ),
        ],
        if (!unmatched && !noMix) ...[
          const SizedBox(height: AppSpacing.md),
          _Label('Length'),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              _Pill(
                label: _choice.bars == null && plan != null
                    ? 'Auto · ${plan.bars} bars'
                    : 'Auto',
                selected: _choice.bars == null,
                onTap: () => _update(_choice.copyWith(bars: () => null)),
              ),
              for (final b in const [2, 4, 8, 16, 32])
                _Pill(
                  label: '$b bars',
                  selected: _choice.bars == b,
                  onTap: () => _update(_choice.copyWith(bars: () => b)),
                ),
            ],
          ),
        ],
        if (!automix) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'AutoMix is off: turn it on to hear your transitions while '
            'you listen.',
            style: context.texts.bodySmall?.copyWith(color: colors.textMuted),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: plan == null || noMix
                    ? null
                    : () {
                        final player = ref.read(playerProvider.notifier);
                        if (previewing) {
                          player.endMixPreview();
                        } else {
                          player.previewMix(pair.out, pair.incoming, plan);
                        }
                      },
                icon: Icon(
                  previewing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                ),
                label: Text(previewing ? 'Stop preview' : 'Preview'),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: colors.textStrong),
              onPressed: _choice.isAuto ? null : () => _update(MixChoice.auto),
              child: const Text('Reset to Auto'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Which pair the player's preview is playing, as a provider for the
/// editor's button.
final _previewingProvider = Provider.autoDispose<String?>((ref) {
  final notifier = ref.read(playerProvider.notifier).previewingMix;
  void listener() => ref.invalidateSelf();
  notifier.addListener(listener);
  ref.onDispose(() => notifier.removeListener(listener));
  return notifier.value;
});

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 160,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: context.colors.accent,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Analyzing both songs…',
            style: context.texts.bodyMedium?.copyWith(
              color: context.colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Message({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Row(
        children: [
          Icon(icon, color: context.colors.textFaint),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: context.texts.bodyMedium?.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  final String text;

  const _Label(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.texts.labelLarge?.copyWith(color: context.colors.textStrong),
  );
}

class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.accent : colors.glassFill,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? colors.accent : colors.glassStroke,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              label,
              style: context.texts.labelLarge?.copyWith(
                color: selected ? Colors.black : colors.textStrong,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tempo and key of both songs, where they meet, and why AutoMix planned
/// it that way.
class _TrackFacts extends StatelessWidget {
  final MixPair pair;
  final BeatMixPlan? plan;

  const _TrackFacts({required this.pair, required this.plan});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    String facts(BeatGrid g) => [
      '${g.bpm.round()} BPM',
      if (g.key case final k?) '${k.name} (${k.camelotName})',
    ].join(' · ');
    String at(double s) =>
        formatDuration(Duration(milliseconds: (s * 1000).round()));
    final style = context.texts.bodySmall?.copyWith(color: colors.textMuted);
    final p = plan;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Out ${facts(pair.outGrid)}'
          '${p == null ? '' : ' · leaves at ${at(p.outStart)}'}',
          style: style,
        ),
        Text(
          'In ${facts(pair.inGrid)}'
          '${p == null ? '' : ' · enters at ${at(p.inStart)}'}'
          '${p == null || (p.speed - 1).abs() < 0.001 ? '' : ' · speed '
                    '${p.speed > 1 ? '+' : ''}'
                    '${((p.speed - 1) * 100).toStringAsFixed(1)}%'}',
          style: style,
        ),
      ],
    );
  }
}

/// The two waves, one over the other, lined up in time as they will play:
/// the outgoing song on top, the incoming one below, the mix as the lit
/// band between them. Dragging a wave sideways moves where that song
/// leaves or enters; on release it settles on the nearest bar.
class _Timeline extends ConsumerStatefulWidget {
  final MixPair pair;
  final BeatMixPlan plan;
  final bool previewing;
  final ValueChanged<double> onMoveOut;
  final ValueChanged<double> onMoveIn;

  const _Timeline({
    required this.pair,
    required this.plan,
    required this.previewing,
    required this.onMoveOut,
    required this.onMoveIn,
  });

  @override
  ConsumerState<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends ConsumerState<_Timeline> {
  static const _height = 168.0;

  /// The drag under way, in seconds of playback: which lane and by how
  /// much.
  bool? _draggingOut;

  /// The preview's playhead: when the mix started, by the clock, and the
  /// furthest point reached.
  DateTime? _mixFrom;
  double? _head;
  Ticker? _ticker;

  /// Where the preview is, in seconds from the start of the mix. Before the
  /// mix it follows the outgoing song; from the mix on, the clock, because
  /// the outgoing song may be repeating its last bar in a loop and its
  /// position goes back and forth. It never goes backwards.
  double? _headNow() {
    _ticker ??= Ticker((_) {
      if (mounted) setState(() {});
    })..start();
    final s = ref.watch(playerProvider);
    final plan = widget.plan;
    final pos = s.position.inMilliseconds / 1000;
    double? at;
    if (_mixFrom case final from?) {
      at = DateTime.now().difference(from).inMicroseconds / 1e6;
    } else if (s.currentIndex == 1) {
      at = (pos - plan.inStart) / plan.speed;
    } else if (s.currentIndex == 0) {
      at = (pos - plan.outStart) / plan.outSpeed;
      if (s.mixing || at >= 0) {
        _mixFrom = DateTime.now().subtract(
          Duration(microseconds: (math.max(0.0, at) * 1e6).round()),
        );
      }
    }
    if (at == null) return _head;
    return _head = math.max(_head ?? at, at);
  }

  double? _resetHead() {
    _ticker?.dispose();
    _ticker = null;
    _mixFrom = null;
    _head = null;
    return null;
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  double _shift = 0;

  /// Seconds shown before the mix and after it.
  static const _before = 12.0;
  static const _after = 10.0;

  double get _mixSeconds => widget.plan.length / widget.plan.outSpeed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final span = _before + _mixSeconds + _after;
    // Where the preview is, in seconds from the start of the mix.
    final head = widget.previewing ? _headNow() : _resetHead();
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final pxPerSecond = width / span;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => setState(() {
            _draggingOut = d.localPosition.dy < _height / 2;
            _shift = 0;
          }),
          onHorizontalDragUpdate: (d) =>
              setState(() => _shift += d.delta.dx / pxPerSecond),
          onHorizontalDragEnd: (_) => _commit(),
          onHorizontalDragCancel: () => setState(() => _draggingOut = null),
          child: Semantics(
            label:
                'Waves of both songs. Drag the top one to change where the '
                'first song leaves, the bottom one to change where the next '
                'song enters.',
            child: CustomPaint(
              size: Size(width, _height),
              painter: _TimelinePainter(
                pair: widget.pair,
                plan: widget.plan,
                before: _before,
                span: span,
                outShift: _draggingOut == true ? _shift : 0,
                inShift: _draggingOut == false ? _shift : 0,
                head: head,
                accent: colors.accent,
                faint: colors.textFaint,
                muted: colors.textMuted,
                labelStyle:
                    context.texts.labelSmall?.copyWith(
                      color: colors.textMuted,
                    ) ??
                    const TextStyle(fontSize: 11),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The wave moved right by [_shift] seconds: the mix now meets that
  /// song earlier.
  void _commit() {
    final out = _draggingOut;
    final shift = _shift;
    setState(() {
      _draggingOut = null;
      _shift = 0;
    });
    if (out == null || shift.abs() < 0.05) return;
    final plan = widget.plan;
    if (out) {
      final g = widget.pair.outGrid;
      final to = (plan.outStart - shift * plan.outSpeed).clamp(
        g.musicStart,
        math.max(g.musicStart, g.musicEnd - g.barLength),
      );
      widget.onMoveOut(to.toDouble());
    } else {
      final g = widget.pair.inGrid;
      final to = (plan.inStart - shift * plan.speed).clamp(
        0.0,
        math.max(0.0, g.musicEnd - 4 * g.barLength),
      );
      widget.onMoveIn(to.toDouble());
    }
  }
}

class _TimelinePainter extends CustomPainter {
  final MixPair pair;
  final BeatMixPlan plan;
  final double before;
  final double span;
  final double outShift;
  final double inShift;
  final double? head;
  final Color accent;
  final Color faint;
  final Color muted;
  final TextStyle labelStyle;

  _TimelinePainter({
    required this.pair,
    required this.plan,
    required this.before,
    required this.span,
    required this.outShift,
    required this.inShift,
    required this.head,
    required this.accent,
    required this.faint,
    required this.muted,
    required this.labelStyle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pps = size.width / span;
    // Seconds from the start of the mix to x.
    double x(double t) => (t + before) * pps;
    final lane = (size.height - 16) / 2;
    final mixEnd = plan.length / plan.outSpeed;

    // The mix, as a lit band across both lanes.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(x(0), 0, x(mixEnd), size.height),
        const Radius.circular(10),
      ),
      Paint()..color = accent.withValues(alpha: 0.12),
    );

    // Outgoing song: second t is at (t - outStart) / outSpeed from the mix.
    _lane(
      canvas,
      size,
      top: 0,
      height: lane,
      wave: pair.outWave,
      grid: pair.outGrid,
      toMix: (t) => (t - plan.outStart) / plan.outSpeed + outShift,
      x: x,
      color: muted,
      // It's heard until the end of the mix, not after.
      until: mixEnd,
      vocals: pair.outVocalsEnd,
      vocalsLabel: 'vocals end',
    );
    // Incoming song: second t is at (t - inStart) / speed.
    _lane(
      canvas,
      size,
      top: lane + 16,
      height: lane,
      wave: pair.inWave,
      grid: pair.inGrid,
      toMix: (t) => (t - plan.inStart) / plan.speed + inShift,
      x: x,
      color: accent,
      from: 0,
      vocals: pair.inVocalsStart,
      vocalsLabel: 'vocals',
    );

    if (head case final h?) {
      final hx = x(h);
      if (hx >= 0 && hx <= size.width) {
        canvas.drawLine(
          Offset(hx, 0),
          Offset(hx, size.height),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 2,
        );
      }
    }
  }

  void _lane(
    Canvas canvas,
    Size size, {
    required double top,
    required double height,
    required List<double> wave,
    required BeatGrid grid,
    required double Function(double t) toMix,
    required double Function(double t) x,
    required Color color,
    double? from,
    double? until,
    double? vocals,
    required String vocalsLabel,
  }) {
    final mid = top + height / 2;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, top, size.width, height));

    // The bars: thin lines, a stronger one every four.
    final bar = grid.barLength;
    if (bar > 0) {
      final line = Paint()..strokeWidth = 1;
      final first = ((-1 - grid.firstBar) / bar).floor();
      for (var k = first; ; k++) {
        final t = grid.firstBar + k * bar;
        final px = x(toMix(t));
        if (px > size.width) break;
        if (px < 0) continue;
        line.color = faint.withValues(alpha: k % 4 == 0 ? 0.45 : 0.18);
        canvas.drawLine(Offset(px, top), Offset(px, top + height), line);
      }
    }

    // The wave, as bars from the middle, dimmed where the song isn't
    // heard.
    final step = 1 / waveformRate;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final width = math.max(1.5, x(step) - x(0) - 1);
    paint.strokeWidth = width;
    for (var i = 0; i < wave.length; i++) {
      final m = toMix(i * step);
      final px = x(m);
      if (px < -width || px > size.width + width) continue;
      final heard =
          (from == null || m >= from) && (until == null || m <= until);
      paint.color = color.withValues(alpha: heard ? 0.9 : 0.25);
      final h = math.max(1.0, wave[i] * (height / 2 - 4));
      canvas.drawLine(Offset(px, mid - h), Offset(px, mid + h), paint);
    }

    // Where the vocals stop or start, from the lyrics.
    if (vocals case final v?) {
      final px = x(toMix(v));
      if (px >= 0 && px <= size.width) {
        final dash = Paint()
          ..color = Colors.white.withValues(alpha: 0.7)
          ..strokeWidth = 1.2;
        for (var y = top; y < top + height; y += 6) {
          canvas.drawLine(Offset(px, y), Offset(px, y + 3), dash);
        }
        final tp = TextPainter(
          text: TextSpan(text: vocalsLabel, style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        final lx = (px + 4).clamp(0.0, size.width - tp.width);
        tp.paint(canvas, Offset(lx, top + 2));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.plan != plan ||
      old.outShift != outShift ||
      old.inShift != inShift ||
      old.head != head ||
      old.accent != accent ||
      old.span != span;
}
