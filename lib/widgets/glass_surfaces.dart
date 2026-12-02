import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import 'native_glass.dart';
import '../design/motion.dart';

/// The glass background of a modal surface: dialog, sheet, menu.
///
/// It exists because the system glass is a *platform view*, and a platform
/// view doesn't behave like a widget during route transitions: the native
/// compositor positions it, so while the sheet slides up or the dialog fades
/// the native pane arrives late and ignores opacity and scale. That is why
/// the real glass comes in **only once the transition is over**: during the
/// animation you see the fallback drawn by Flutter, which animates
/// correctly, and the swap happens when the surface is already still, where
/// it goes unnoticed.
class GlassPanel extends StatefulWidget {
  final double radius;

  /// How much material shows. Lower = more transparent.
  final double opacity;

  /// The fallback tint, where the system glass isn't available (Windows,
  /// tests, and transition frames).
  final Color fallbackTint;

  final Widget child;

  const GlassPanel({
    super.key,
    required this.child,
    this.radius = AppRadius.xl,
    this.opacity = 0.72,
    this.fallbackTint = AppColors.ink700,
  });

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  Animation<double>? _routeAnimation;
  bool _settled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anim = ModalRoute.of(context)?.animation;
    if (identical(anim, _routeAnimation)) return;
    _routeAnimation?.removeStatusListener(_onStatus);
    _routeAnimation = anim;
    // Outside a modal route there is nothing to wait for.
    if (anim == null) {
      _settled = true;
      return;
    }
    anim.addStatusListener(_onStatus);
    _settled = anim.status == AnimationStatus.completed;
  }

  void _onStatus(AnimationStatus status) {
    final settled = status == AnimationStatus.completed;
    if (settled == _settled || !mounted) return;
    setState(() => _settled = settled);
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Blob: menus and sheets are solid surfaces, not glass. The 82% blurred
    // veil let the player controls show through under the menu, and the
    // entries read over a ghost icon.
    final fallback = ColoredBox(color: widget.fallbackTint);

    return ClipRRect(
      borderRadius: AppRadius.br(widget.radius),
      child: Stack(
        children: [
          Positioned.fill(
            child: _settled
                ? NativeGlass(
                    radius: widget.radius,
                    opacity: widget.opacity,
                    fallback: fallback,
                  )
                : fallback,
          ),
          // The 1px outline: the glass alone doesn't separate the surface
          // from the content when a light cover sits behind it.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: AppRadius.br(widget.radius),
                  border: Border.all(color: AppColors.glassStroke),
                ),
              ),
            ),
          ),
          // Its own transparent Material: inside showGeneralDialog there is
          // none above, and without it the text comes out underlined yellow.
          Material(type: MaterialType.transparency, child: widget.child),
        ],
      ),
    );
  }
}

/// A button of a [showGlassAlert].
class GlassAlertAction<T> {
  final String label;

  /// What the alert returns when it is pressed.
  final T? value;

  /// The main action: bold, like on iOS, and also chosen by Enter on the
  /// keyboard.
  final bool isDefault;

  /// In red: deleting something.
  final bool isDestructive;

  /// Disabled while false, for example with the name still empty.
  final ValueListenable<bool>? enabled;

  const GlassAlertAction({
    required this.label,
    this.value,
    this.isDefault = false,
    this.isDestructive = false,
    this.enabled,
  });
}

/// An alert like the iOS ones, on system glass.
///
/// Narrow and centered, with the background dimmed: the old dialog stretched
/// across the whole Mac window, with a two-meter-long text field and the
/// buttons lost in a corner. Here title and message sit in the middle and
/// the buttons take the full width, split by a hairline, with the main
/// action in bold — the shape that is instantly recognizable on iPhone.
///
/// On the root navigator, so it also covers the tab bar and now playing.
Future<T?> showGlassAlert<T>({
  required BuildContext context,
  required String title,
  String? message,
  Widget? content,

  /// Above the title: a large mark, like an app icon in iOS alerts.
  Widget? icon,
  required List<GlassAlertAction<T>> actions,
}) {
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: AppMotion.fast,
    // Like iOS: it appears slightly larger and settles, instead of rising.
    transitionBuilder: (ctx, anim, _, child) {
      final t = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: t,
        child: ScaleTransition(
          scale: Tween(begin: 1.08, end: 1.0).animate(t),
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, _, _) => _GlassAlert<T>(
      title: title,
      message: message,
      content: content,
      icon: icon,
      actions: actions,
    ),
  );
}

/// Asks for a name: "New Playlist", "Rename Playlist", "Save Preset".
///
/// Returns the text trimmed of surrounding spaces, or null if cancelled. The
/// confirm button stays disabled while the field is empty: pressing
/// "Create" and seeing nothing happen was the previous behavior.
Future<String?> showGlassTextPrompt({
  required BuildContext context,
  required String title,
  String? message,
  String hint = '',
  String initial = '',
  required String confirmLabel,

  /// For addresses and codes: no initial capital, no corrections or
  /// suggestions, which would ruin them.
  bool verbatim = false,
}) async {
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  final filled = ValueNotifier(initial.trim().isNotEmpty);
  controller.addListener(
    () => filled.value = controller.text.trim().isNotEmpty,
  );

  final ok = await showGlassAlert<bool>(
    context: context,
    title: title,
    message: message,
    content: Builder(
      builder: (ctx) => GlassAlertField(
        controller: controller,
        hint: hint,
        verbatim: verbatim,
        onSubmitted: (v) {
          if (v.trim().isNotEmpty) Navigator.of(ctx).pop(true);
        },
      ),
    ),
    actions: [
      const GlassAlertAction(label: 'Cancel', value: false),
      GlassAlertAction(
        label: confirmLabel,
        value: true,
        isDefault: true,
        enabled: filled,
      ),
    ],
  );
  final text = controller.text.trim();
  // After the exit transition, not right away: the field is still on screen
  // while the alert fades, and an already disposed controller would make it throw.
  Future<void>.delayed(AppMotion.base, () {
    controller.dispose();
    filled.dispose();
  });
  return ok == true && text.isNotEmpty ? text : null;
}

/// Asks for confirmation before an action that can't be undone.
Future<bool> showGlassConfirm({
  required BuildContext context,
  required String title,
  String? message,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final ok = await showGlassAlert<bool>(
    context: context,
    title: title,
    message: message,
    actions: [
      const GlassAlertAction(label: 'Cancel', value: false),
      GlassAlertAction(
        label: confirmLabel,
        value: true,
        isDefault: !destructive,
        isDestructive: destructive,
      ),
    ],
  );
  return ok == true;
}

/// The text field of an alert, like the iOS one.
///
/// A small, flat, low rectangle, without the theme's colored outline: on
/// glass, a bright accent border around a field as wide as the whole alert
/// was the most conspicuous thing in the window.
class GlassAlertField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onSubmitted;
  final bool verbatim;

  const GlassAlertField({
    super.key,
    required this.controller,
    this.hint = '',
    this.onSubmitted,
    this.verbatim = false,
  });

  @override
  Widget build(BuildContext context) {
    const border = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide.none,
    );
    return TextField(
      controller: controller,
      autofocus: true,
      textCapitalization: verbatim
          ? TextCapitalization.none
          : TextCapitalization.sentences,
      autocorrect: !verbatim,
      enableSuggestions: !verbatim,
      keyboardType: verbatim ? TextInputType.url : null,
      textInputAction: TextInputAction.done,
      onSubmitted: onSubmitted,
      style: context.texts.bodyLarge,
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.08),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 10,
        ),
        border: border,
        enabledBorder: border,
        focusedBorder: border,
      ),
    );
  }
}

class _GlassAlert<T> extends StatelessWidget {
  final String title;
  final String? message;
  final Widget? content;
  final Widget? icon;
  final List<GlassAlertAction<T>> actions;

  const _GlassAlert({
    required this.title,
    required this.message,
    required this.content,
    required this.actions,
    this.icon,
  });

  /// The width of an iOS alert, even on a 1600px window.
  static const width = 300.0;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final hairline = Colors.white.withValues(alpha: 0.12);
    // Two buttons side by side; more than that, one below the other, like iOS.
    final sideBySide = actions.length <= 2;

    Widget button(GlassAlertAction<T> a) => _AlertButton<T>(action: a);

    return Padding(
      // Above the keyboard, when present: without it, on iPhone the name field
      // ended up under the keys while typing.
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Center(
        child: SizedBox(
          width: math.min(width, mq.size.width - AppSpacing.xl * 2),
          child: GlassPanel(
            radius: AppRadius.xl,
            fallbackTint: AppColors.ink700,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (icon != null) ...[
                        Center(child: icon),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: context.texts.headlineSmall,
                      ),
                      if (message != null) ...[
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          message!,
                          textAlign: TextAlign.center,
                          style: context.texts.bodyMedium?.copyWith(
                            color: context.colors.textMuted,
                          ),
                        ),
                      ],
                      if (content != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        content!,
                      ],
                    ],
                  ),
                ),
                Divider(height: 0.5, thickness: 0.5, color: hairline),
                if (sideBySide)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0)
                            VerticalDivider(
                              width: 0.5,
                              thickness: 0.5,
                              color: hairline,
                            ),
                          Expanded(child: button(actions[i])),
                        ],
                      ],
                    ),
                  )
                else
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0)
                      Divider(height: 0.5, thickness: 0.5, color: hairline),
                    button(actions[i]),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AlertButton<T> extends StatelessWidget {
  final GlassAlertAction<T> action;

  const _AlertButton({required this.action});

  @override
  Widget build(BuildContext context) {
    final enabled = action.enabled ?? const AlwaysStoppedAnimation(true);
    return ValueListenableBuilder<bool>(
      valueListenable: enabled,
      builder: (context, on, _) {
        final color = !on
            ? context.colors.textMuted.withValues(alpha: 0.5)
            : action.isDestructive
            ? context.colors.danger
            : context.colors.accent;
        return InkWell(
          onTap: on ? () => Navigator.of(context).pop(action.value) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Text(
              action.label,
              textAlign: TextAlign.center,
              style: context.texts.titleMedium?.copyWith(
                color: color,
                fontWeight: action.isDefault
                    ? FontWeight.w800
                    : FontWeight.w500,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A bottom sheet on system glass.
///
/// Detached from the edges instead of stuck to the bottom: a platform view
/// can't be clipped reliably halfway (rounded top corners, straight bottom
/// ones), and the floating surface is also the shape Apple uses today —
/// consistent with the pill chrome of the rest of the app.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    // On the root navigator, not the tab's one.
    //
    // The shell draws the tab bar and now playing, outside the tabs'
    // navigators: a sheet opened inside a tab ended up *under* them, with the
    // last entries covered. On the root it covers everything, which is what
    // you expect from a modal surface.
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    isScrollControlled: true,
    // Rises with the iOS sheet spring, not the Material curve.
    sheetAnimationStyle: AnimationStyle(
      duration: AppSprings.present.settle,
      curve: AppSprings.present,
      reverseDuration: AppSprings.dismiss.settle,
      reverseCurve: AppSprings.dismiss.flipped,
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.sm,
        0,
        AppSpacing.sm,
        MediaQuery.of(ctx).padding.bottom + AppSpacing.sm,
      ),
      child: GlassPanel(
        radius: 30,
        fallbackTint: AppColors.ink800,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _DragHandle(),
            // Scrollable: with many playlists the content exceeds the allowed
            // height and a Column doesn't scroll, it overflows.
            Flexible(child: SingleChildScrollView(child: builder(ctx))),
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      ),
    ),
  );
}

/// At the top of the sheet, in place of the grey bar: a small blob in the
/// track's color, alive like all the others. It still says "pull down".
class _DragHandle extends StatelessWidget {
  const _DragHandle();

  @override
  Widget build(BuildContext context) {
    final color = context.colors.accentMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: SizedBox(
        width: 30,
        height: 10,
        child: SpotMotionBuilder(
          builder: (context, t) => DecoratedBox(
            decoration: ShapeDecoration(
              color: color,
              shape: SpotBorder(
                seed: 'sheet-handle',
                wobble: 0.7,
                time: t,
                music: SpotMotion.musicOf(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An entry of the pointer menu.
class GlassMenuItem<T> {
  final T value;
  final IconData icon;
  final String label;
  final bool enabled;
  final bool isDestructive;

  const GlassMenuItem({
    required this.value,
    required this.icon,
    required this.label,
    this.enabled = true,
    this.isDestructive = false,
  });
}

/// The contextual menu at the pointer, on system glass.
///
/// It can't be obtained from [showMenu]: that draws its own surface as an
/// opaque Material and doesn't accept a background, so the panel has to be
/// built by hand on a transparent route.
Future<T?> showGlassMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<GlassMenuItem<T>> items,
}) {
  // Blob: no panel. Each entry is a blob dot with the icon in the track's
  // color, and the word beside it; the page below darkens so the words can
  // be read. The dots appear one after another, from the touched point.
  return showGeneralDialog<T>(
    context: context,
    // Like the sheet: above the shell chrome, not below.
    useRootNavigator: true,
    barrierColor: Colors.black.withValues(alpha: 0.78),
    barrierDismissible: true,
    barrierLabel: 'Close menu',
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, anim, _) => CustomSingleChildLayout(
      delegate: _MenuLayout(globalPosition),
      child: IntrinsicWidth(
        // Scrollable: with many entries (the equalizer presets, the
        // playlists) the menu exceeds the screen.
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, item) in items.indexed)
                _MenuEntrance(
                  animation: anim,
                  index: i,
                  count: items.length,
                  child: _MenuRow<T>(
                    item: item,
                    onTap: () => Navigator.of(ctx).pop(item.value),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: anim, curve: AppMotion.standard),
      child: child,
    ),
  );
}

/// Each entry arrives a moment after the previous one, dropping slightly
/// and growing from its dot.
class _MenuEntrance extends StatelessWidget {
  final Animation<double> animation;
  final int index;
  final int count;
  final Widget child;

  const _MenuEntrance({
    required this.animation,
    required this.index,
    required this.count,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final start = (index / (count + 2)).clamp(0.0, 0.7);
    final t = CurvedAnimation(
      parent: animation,
      curve: Interval(
        start,
        (start + 0.45).clamp(0.0, 1.0),
        curve: Curves.easeOutBack,
      ),
      reverseCurve: Curves.easeIn,
    );
    return FadeTransition(
      opacity: t,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, -0.25),
          end: Offset.zero,
        ).animate(t),
        child: child,
      ),
    );
  }
}

class _MenuRow<T> extends StatefulWidget {
  final GlassMenuItem<T> item;
  final VoidCallback onTap;

  const _MenuRow({required this.item, required this.onTap});

  @override
  State<_MenuRow<T>> createState() => _MenuRowState<T>();
}

/// A menu entry: the icon in the track's color, the word in the titles'
/// typeface, and with the mouse over, a soft background in the track's
/// color. Destructive entries in red.
class _MenuRowState<T> extends State<_MenuRow<T>> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = context.colors;
    final tint = !item.enabled
        ? colors.textFaint
        : item.isDestructive
        ? colors.danger
        : colors.accent;
    final lit = _hover && item.enabled;

    return MouseRegion(
      cursor: item.enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.enabled ? widget.onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              // The dot: dark with the icon in the track's color; with the
              // mouse over it fills with the color and the icon turns black.
              AnimatedScale(
                scale: lit ? 1.12 : 1,
                duration: AppMotion.fast,
                curve: Curves.easeOutBack,
                child: SpotMotionBuilder(
                  builder: (context, t) => AnimatedContainer(
                    duration: AppMotion.fast,
                    width: 42,
                    height: 42,
                    decoration: ShapeDecoration(
                      color: lit ? tint : AppColors.ink700,
                      shape: SpotBorder(
                        seed: 'menu-${item.icon.codePoint}',
                        wobble: 0.8,
                        time: t,
                        music: SpotMotion.musicOf(context),
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: lit ? 0 : 0.1),
                        ),
                      ),
                    ),
                    child: Icon(
                      item.icon,
                      size: 20,
                      color: lit ? AppColors.ink900 : tint,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: AppMotion.fast,
                  style: context.texts.titleMedium!.copyWith(
                    color: !item.enabled
                        ? colors.textFaint
                        : item.isDestructive
                        ? colors.danger
                        : (lit ? tint : colors.textStrong),
                    shadows: const [
                      Shadow(color: Color(0xCC000000), blurRadius: 10),
                    ],
                  ),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps the panel under the pointer, but inside the screen.
class _MenuLayout extends SingleChildLayoutDelegate {
  final Offset target;

  const _MenuLayout(this.target);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(
      Size(
        math.min(340, constraints.maxWidth - AppSpacing.md),
        constraints.maxHeight - AppSpacing.md,
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double fit(double wanted, double available, double extent) {
      final limit = math.max(AppSpacing.xs, available - extent - AppSpacing.xs);
      return wanted.clamp(AppSpacing.xs, limit);
    }

    return Offset(
      fit(target.dx, size.width, childSize.width),
      fit(target.dy, size.height, childSize.height),
    );
  }

  @override
  bool shouldRelayout(_MenuLayout oldDelegate) => oldDelegate.target != target;
}

/// A button that opens [showGlassMenu] anchored below itself.
///
/// Replaces [PopupMenuButton], which draws its own Material surface and
/// doesn't accept a glass background.
class GlassMenuButton<T> extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final Color? color;
  final List<GlassMenuItem<T>> Function(BuildContext ctx) itemBuilder;
  final ValueChanged<T> onSelected;

  const GlassMenuButton({
    super.key,
    required this.icon,
    required this.itemBuilder,
    required this.onSelected,
    this.tooltip,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, color: color),
      tooltip: tooltip,
      onPressed: () async {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        // Anchored to the bottom-left corner of the button, like the system
        // menu does; the delegate brings it back inside the screen if the
        // button is on the edge.
        final anchor = box.localToGlobal(Offset(0, box.size.height));
        final items = itemBuilder(context);
        if (items.isEmpty) return;
        final selected = await showGlassMenu<T>(
          context: context,
          globalPosition: anchor,
          items: items,
        );
        if (selected != null) onSelected(selected);
      },
    );
  }
}
