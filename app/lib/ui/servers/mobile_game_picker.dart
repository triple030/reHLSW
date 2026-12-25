import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../core/servers_model.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopTag;
import '../widgets/field.dart';
import '../widgets/paint.dart';
import '../window/window_frame.dart' show ModalScrim;

/// WCAG contrast ratio between two opaque colors.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return la >= lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

/// Readable foreground ink for mobile/tablet controls painted on [RehlswColors.selection].
/// Keeps [RehlswColors.onSelection] when contrast is already >= 4.5:1; otherwise picks black or white
/// (for example 2003 Original gold `#958831` gets `#000000` at 5.84:1 instead of `#D8DED3` at 2.62:1).
Color selectionInk(RehlswColors c) {
  final on = c.onSelection;
  if (contrastRatio(c.selection, on) >= 4.5) {
    return on;
  }
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);
  return contrastRatio(c.selection, black) >= contrastRatio(c.selection, white) ? black : white;
}

/// Readable muted chrome text color on mobile/tablet shells (prefers [RehlswColors.textSecondary] on kit skins).
Color compactMutedInk(RehlswColors c) => c.kit != null ? c.textSecondary : c.textMuted;

/// Shared slide-up bottom sheet frame with scrim, Escape handling, and top border styling.
class MobileSheetFrame extends StatelessWidget {
  const MobileSheetFrame({
    super.key,
    required this.sheetKey,
    required this.maxHeightFactor,
    required this.minHeight,
    required this.onClose,
    required this.child,
  });

  final Key sheetKey;
  final double maxHeightFactor;
  final double minHeight;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return ThemedModal(
      onEscape: onClose,
      builder: (context, theme, metrics) => LayoutBuilder(
        builder: (context, box) {
          final maxH = math.min(box.maxHeight, math.max(minHeight, box.maxHeight * maxHeightFactor));
          final radius = c.hasSharpCorners
              ? BorderRadius.zero
              : const BorderRadius.vertical(top: Radius.circular(12));
          final deco = c.isBevel3d
              ? BoxDecoration(color: c.content, border: c.bevelBorder(raised: true))
              : BoxDecoration(
                  color: c.content,
                  borderRadius: radius,
                  border: Border(top: BorderSide(color: c.edge)),
                );
          return Stack(
            children: <Widget>[
              Positioned.fill(child: IgnorePointer(child: ColoredBox(color: c.smoke))),
              Positioned.fill(child: ModalScrim(onTap: onClose)),
              Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  key: sheetKey,
                  constraints: BoxConstraints(maxHeight: maxH, minWidth: box.maxWidth),
                  child: DecoratedBox(
                    decoration: deco,
                    child: ClipRRect(borderRadius: radius, child: child),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 40x40 touch close button used by mobile bottom sheets.
class MobileSheetCloseButton extends StatelessWidget {
  const MobileSheetCloseButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return Semantics(
      button: true,
      label: tr('Close'),
      child: Interactive(
        onTap: onTap,
        builder: (context, s) => Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: s == Pointer.pressed ? c.selection : (s == Pointer.hover ? c.hover : null),
            borderRadius: c.hasSharpCorners ? null : BorderRadius.circular(4),
          ),
          child: CaptionGlyphView(
            CaptionGlyph.close,
            color: s == Pointer.pressed ? selectionInk(c) : (s == Pointer.rest ? c.textSecondary : c.text),
          ),
        ),
      ),
    );
  }
}

/// Centered subtle drag handle for mobile bottom sheets.
class MobileDragHandle extends StatelessWidget {
  const MobileDragHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: c.separator,
          borderRadius: c.hasSharpCorners ? null : BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Monochrome 16x16 funnel glyph for responsive toolbars.
class CompactFilterGlyph extends CustomPainter {
  const CompactFilterGlyph(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(2, 3)
      ..lineTo(14, 3)
      ..lineTo(9.5, 8.2)
      ..lineTo(9.5, 13)
      ..lineTo(6.5, 11.8)
      ..lineTo(6.5, 8.2)
      ..close();
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(CompactFilterGlyph old) => old.color != color;
}

/// Monochrome 16x16 vertical three-dot glyph for responsive overflow menus.
class CompactMoreDots extends CustomPainter {
  const CompactMoreDots(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    const r = 1.4;
    canvas
      ..drawCircle(const Offset(8, 3.5), r, p)
      ..drawCircle(const Offset(8, 8), r, p)
      ..drawCircle(const Offset(8, 12.5), r, p);
  }

  @override
  bool shouldRepaint(CompactMoreDots old) => old.color != color;
}

/// Bottom navigation tab item for the mobile shell (48px tall touch target).
class MobileBottomNavTab extends StatelessWidget {
  const MobileBottomNavTab({super.key, required this.label, required this.icon, required this.active, required this.onTap});

  final String label;
  final RehlswIcon icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return Expanded(
      child: Interactive(
        onTap: onTap,
        builder: (context, s) {
          final pressed = s == Pointer.pressed;
          final fg = pressed
              ? selectionInk(c)
              : (active ? c.text : (s == Pointer.hover ? c.text : compactMutedInk(c)));
          return Container(
            height: 48,
            decoration: BoxDecoration(
              color: pressed ? c.selection : (s == Pointer.hover ? c.hover : null),
              border: Border(top: BorderSide(color: active ? c.indicator : c.fixedTransparent, width: 2)),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                SkinIcon(icon, color: fg),
                const SizedBox(height: 2),
                Label(label, style: active ? t.secondary.copyWith(fontWeight: FontWeight.w700) : t.secondary, color: fg, ellipsis: true),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Touch-friendly square icon button shared by mobile (40px) and tablet (36px) shells.
class CompactIconButton extends StatelessWidget {
  const CompactIconButton({
    super.key,
    required this.tip,
    this.child,
    this.iconBuilder,
    this.size = 40,
    this.onTap,
    this.active = false,
    this.dot = false,
  }) : assert(child != null || iconBuilder != null);

  final String tip;
  final Widget? child;
  final Widget Function(Color fg, bool onSelection)? iconBuilder;
  final double size;
  final VoidCallback? onTap;
  final bool active;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return Semantics(
      button: true,
      label: tr(tip),
      child: Interactive(
        onTap: onTap,
        builder: (context, s) {
          final onSel = active || (onTap != null && s == Pointer.pressed);
          final fg = onTap == null ? c.textDisabled : (onSel ? selectionInk(c) : c.text);
          final dotColor = onSel ? selectionInk(c) : c.indicator;
          return Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: active
                ? c.themedBox(color: c.selection, radius: c.hasSharpCorners ? 0 : 4, borderColor: c.edge, raised: false)
                : BoxDecoration(
                    color: onTap != null && s == Pointer.pressed ? c.selection : (s == Pointer.hover ? c.hover : null),
                    borderRadius: c.hasSharpCorners ? null : BorderRadius.circular(4),
                  ),
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                iconBuilder != null ? iconBuilder!(fg, onSel) : child!,
                if (dot)
                  Positioned(
                    right: -3,
                    top: -3,
                    child: Container(width: 6, height: 6, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Full-height touch game picker sheet reusing [ServersModel.pickerSections].
class MobileGamePickerSheet extends StatefulWidget {
  const MobileGamePickerSheet({
    super.key,
    required this.model,
    required this.onPick,
    required this.onClose,
  });

  final ServersModel model;
  final ValueChanged<String> onPick;
  final VoidCallback onClose;

  @override
  State<MobileGamePickerSheet> createState() => _MobileGamePickerSheetState();
}

sealed class _PickerRowItem {
  const _PickerRowItem();
}

final class _PickerAllItem extends _PickerRowItem {
  const _PickerAllItem();
}

final class _PickerSectionItem extends _PickerRowItem {
  const _PickerSectionItem(this.title);
  final String title;
}

final class _PickerGameItem extends _PickerRowItem {
  const _PickerGameItem(this.game);
  final String game;
}

class _MobileGamePickerSheetState extends State<MobileGamePickerSheet> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    final parts = md.pickerSections(_query.text);
    final items = <_PickerRowItem>[];
    if (md.tab != ServersTab.internet && _query.text.trim().isEmpty) {
      items.add(const _PickerAllItem());
    }
    var gameCount = 0;
    for (final (heading, games) in parts) {
      if (heading.isNotEmpty) {
        items.add(_PickerSectionItem(heading));
      }
      for (final g in games) {
        items.add(_PickerGameItem(g));
        gameCount++;
      }
    }
    final currentGame = md.game.contains(ServersModel.modSep) ? md.realName(md.game) : md.game;

    return MobileSheetFrame(
      sheetKey: const ValueKey<String>('mobile:game-picker'),
      maxHeightFactor: 0.90,
      minHeight: 300,
      onClose: widget.onClose,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.separator))),
            child: Row(
              children: <Widget>[
                Expanded(child: Label('Choose game', style: t.title, color: c.text)),
                MobileSheetCloseButton(
                  key: const ValueKey<String>('mobile-picker:close'),
                  onTap: widget.onClose,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: SkinField(
              key: const ValueKey<String>('mobile-picker:search'),
              controller: _query,
              placeholder: 'Filter games',
              heightPx: 40,
              autofocus: true,
              maxLength: 60,
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(
            child: ColoredBox(
              color: c.list,
              child: gameCount == 0 && items.isEmpty
                  ? Center(child: Label('No matching games.', style: t.body, color: compactMutedInk(c)))
                  : ListView.builder(
                      padding: EdgeInsets.zero,
                      itemCount: items.length,
                      itemBuilder: (context, index) => switch (items[index]) {
                        _PickerAllItem() => Interactive(
                          key: const ValueKey<String>('mobile-picker:all'),
                          onTap: () => widget.onPick(''),
                          builder: (context, s) {
                            final onSel = md.game.isEmpty || s == Pointer.pressed;
                            final ink = selectionInk(c);
                            return Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: onSel ? c.selection : (s == Pointer.hover ? c.hover : null),
                                border: Border(bottom: BorderSide(color: c.separator)),
                              ),
                              child: Row(
                                children: <Widget>[
                                  SkinIcon(RehlswIcon.globe, color: onSel ? ink : c.textSecondary),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Label(
                                      'All games',
                                      style: t.body,
                                      color: onSel ? ink : c.text,
                                      ellipsis: true,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        _PickerSectionItem(:final title) => Container(
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          color: c.sidebar,
                          alignment: Alignment.centerLeft,
                          child: Label(title, style: t.secondary, color: compactMutedInk(c)),
                        ),
                        _PickerGameItem(:final game) => Interactive(
                          key: ValueKey<String>('mobile-picker:$game'),
                          onTap: () => widget.onPick(game),
                          builder: (context, s) {
                            final active = game == currentGame || s == Pointer.pressed;
                            final ink = selectionInk(c);
                            return Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: active ? c.selection : (s == Pointer.hover ? c.hover : null),
                                border: Border(bottom: BorderSide(color: c.separator)),
                              ),
                              child: Row(
                                children: <Widget>[
                                  GameIcon(md.iconOf(game)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Label(
                                      md.gameLabel(game),
                                      style: t.body,
                                      color: active ? ink : c.text,
                                      ellipsis: true,
                                    ),
                                  ),
                                  if (md.desktopOnly(game)) ...<Widget>[
                                    const SizedBox(width: 6),
                                    DesktopTag(color: active ? ink : c.textSecondary),
                                  ],
                                  if (md.isPinned(game)) ...<Widget>[
                                    const SizedBox(width: 6),
                                    SkinIcon(RehlswIcon.star, color: active ? ink : c.star),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
