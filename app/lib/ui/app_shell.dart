import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../core/ui_settings.dart';
import '../theme/theme.dart';
import 'servers/retro_look.dart';
import 'servers/retro_modern.dart';
import 'widgets/menus.dart';
import 'window/native_window.dart';
import 'window/window_keys.dart';

/// Colours and sizes follow UiSettings (theme, size preset, text zoom) live across every open window (13 S28, S75, S76).
class Skin extends StatefulWidget {
  const Skin({super.key, required this.ui, this.colors, required this.child});

  final UiSettings ui;
  final RehlswColors? colors;
  final Widget child;

  @override
  State<Skin> createState() => _SkinState();
}

class _SkinState extends State<Skin> {
  plat.SizePreset? _preset;
  int? _px;
  Object? _kitId;
  late RehlswMetrics _baseMetrics;
  late RehlswMetrics _metrics;

  void _syncMetrics(Object? kit, RehlswMetrics Function(RehlswMetrics) applyKit) {
    final s = widget.ui;
    if (!identical(s.preset, _preset) || s.textPx != _px) {
      _preset = s.preset;
      _px = s.textPx;
      _baseMetrics = metricsFor(preset: s.preset, textPx: s.textPx);
      _kitId = null;
    }
    if (_kitId == null || !identical(_kitId, kit ?? _noKit)) {
      _kitId = kit ?? _noKit;
      _metrics = kit == null ? _baseMetrics : applyKit(_baseMetrics);
    }
  }

  static const Object _noKit = Object();

  /// The look a skin draws: a colour theme of the same skin keeps open menus, recoloured (13 S28b).
  static String _lookOfUi(UiSettings ui) => ui.skin;

  String _look = '';

  /// 13 S28b: another look chosen in any window closes every open menu at once, before the windows are built anew.
  void _lookChanged() {
    final look = _lookOfUi(widget.ui);
    if (look != _look) {
      _look = look;
      OpenPopups.closeAll();
    }
  }

  @override
  void initState() {
    super.initState();
    _look = _lookOfUi(widget.ui);
    widget.ui.addListener(_lookChanged);
  }

  @override
  void didUpdateWidget(Skin old) {
    super.didUpdateWidget(old);
    if (!identical(old.ui, widget.ui)) {
      old.ui.removeListener(_lookChanged);
      _look = _lookOfUi(widget.ui);
      widget.ui.addListener(_lookChanged);
    }
  }

  @override
  void dispose() {
    widget.ui.removeListener(_lookChanged);
    super.dispose();
  }

  /// reHLSW Retro (13 S100b, S100e): the one-window Servers window in the modern look.
  Widget _retro(Widget child) =>
      widget.ui.oneWindow ? RetroScope(look: _lookOf(widget.ui.toolbarIcons), child: child) : child;

  /// The look of reHLSW Retro in the tool bar mode (05 L0, 13 S100p): one constant each, so the scope tells its
  /// children only when the mode changes.
  static RetroLook _lookOf(bool iconsOnly) =>
      iconsOnly ? const ModernShellLook(iconsOnly: true) : const ModernShellLook();
  final GlobalKey _content = GlobalKey(debugLabel: 'skin content');

  @override
  Widget build(BuildContext context) {
    final win = NativeWindow.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.ui, win.composited]),
      builder: (context, _) {
        final comp = widget.ui.composited && win.composited.value;
        final colors = widget.colors ?? widget.ui.colorsFor(composited: comp);
        final kit = colors.kit;
        final content = KeyedSubtree(key: _content, child: widget.child);
        // a kit skin keeps its own chrome sizes (13 S90); cached across colour drags so metrics/text stay identical
        _syncMetrics(kit, (b) => kit!.chrome(b));
        final text = widget.ui.textStylesFor(_metrics, colors: colors);
        // only a kit skin's shorter title bar moves further windows (13 S90); reHLSW at any size keeps 0
        NativeWindow.heightShift = kit == null ? 0 : _baseMetrics.heightTitleBar - _metrics.heightTitleBar;
        final theme = RehlswTheme(
          colors: colors,
          metrics: _metrics,
          text: text,
          listExtra: (widget.ui.preset.text - 11).toDouble(),
          smoothWindows: widget.ui.smoothWindows,
          // 13 S100d: the content moves between the shapes, it is never built anew (windows keep their state)
          child: _retro(content),
        );
        return DefaultTextStyle(
          style: text.body.copyWith(color: colors.text),
          child: theme,
        );
      },
    );
  }
}

/// Ctrl+Plus (also Ctrl+= and keypad +) bigger, Ctrl+Minus smaller, Ctrl+0 back (13-settings S30); Ctrl+W closes this
/// window, Ctrl+Shift+W every window, the program stays in the notification area (S30a). The keys the window puts in
/// [WindowKeys] act wherever the focus is in the view (05 L2f).
class TextSizeKeys extends StatefulWidget {
  const TextSizeKeys({super.key, required this.ui, required this.child, this.closeKeys = true});

  final UiSettings ui;
  final Widget child;

  /// Ctrl+W and Ctrl+Shift+W act here.
  final bool closeKeys;

  @override
  State<TextSizeKeys> createState() => _TextSizeKeysState();
}

class _TextSizeKeysState extends State<TextSizeKeys> {
  final WindowKeys _keys = WindowKeys();

  @override
  Widget build(BuildContext context) {
    final ui = widget.ui;
    final closeKeys = widget.closeKeys;
    void up() => ui.stepText(1);
    void down() => ui.stepText(-1);
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        // in a browser these are its own zoom
        if (!kIsWeb) ...<ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.equal, control: true): up,
          const SingleActivator(LogicalKeyboardKey.add, control: true): up,
          const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true): up,
          const CharacterActivator('+', control: true): up,
          const SingleActivator(LogicalKeyboardKey.minus, control: true): down,
          const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true): down,
          const SingleActivator(LogicalKeyboardKey.digit0, control: true): ui.resetText,
          const SingleActivator(LogicalKeyboardKey.numpad0, control: true): ui.resetText,
        },
        if (closeKeys) const SingleActivator(LogicalKeyboardKey.keyW, control: true): () => unawaited(NativeWindow.of(context).close()),
        if (closeKeys) const SingleActivator(LogicalKeyboardKey.keyW, control: true, shift: true): NativeWindow.closeAll,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _keys.handle,
        child: WindowKeysScope(keys: _keys, child: widget.child),
      ),
    );
  }
}
