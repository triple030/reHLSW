import 'dart:math' as math;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/widgets.dart';

import '../../core/desktop_platform.dart';
import '../../core/host_caps.dart' show needsDesktopQueriesNote, needsDesktopText;
import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../../web/web_stage.dart';
import 'controls.dart';
import 'paint.dart';

/// Where the desktop app is downloaded, and how the page names that address.
const String desktopAppUrl = 'https://github.com/triple030/reHLSW';
const String desktopAppAddress = 'github.com/triple030/reHLSW';
const String desktopAppDownloadUrl = 'https://github.com/triple030/reHLSW/releases/latest';
const String desktopAppDownloadAddress = 'github.com/triple030/reHLSW/releases/latest';

/// The chat of the project, and how the page names that address.
const String discordUrl = 'https://discord.gg/JsQGqjFXR';
const String discordAddress = 'discord.gg/JsQGqjFXR';

/// Opens an address of the project ([desktopAppUrl], [discordUrl]) in a new tab (replaceable in tests).
void Function(String url) openDesktopApp = (u) => DesktopPlatform.current.openHttpsUrl(u);

/// The one blue of the web version. It marks the desktop app, and the chosen one of the shortcuts on the ground.
abstract final class DesktopAppBlue {
  static const Color fill = Color(0xFF2563EB);
  static const Color hover = Color(0xFF1D4ED8);
  static const Color mark = Color(0xFF3B82F6);
  static const Color ink = Color(0xFFFFFFFF);

  /// The blues of a link in a text, the strongest first: for dark grounds, for white, for light grey, then the light
  /// ones a ground of middle tone needs (the olive of 2003).
  static const List<Color> links = <Color>[mark, fill, hover, Color(0xFF60A5FA), Color(0xFF7CB8FF), Color(0xFFA9D0FF)];

  /// Contrast of two colours as WCAG counts it.
  static double contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
  }

  /// The first of [links] that reads on [ground] (4.5 to 1), else the one that reads best.
  static Color linkOn(Color ground) {
    var best = links.first;
    for (final c in links) {
      if (contrast(c, ground) >= 4.5) {
        return c;
      }
      if (contrast(c, ground) > contrast(best, ground)) {
        best = c;
      }
    }
    return best;
  }
}

/// Corners as the buttons of the look have them.
double _radiusOf(BuildContext context, double radius) {
  final c = RehlswTheme.of(context);
  return c.kit != null || c.hasSharpCorners ? 0 : radius;
}

/// A blue button to the desktop app's page.
class DesktopAppButton extends StatelessWidget {
  const DesktopAppButton(this.label, {super.key, required this.height, this.padding = 10, this.url = desktopAppUrl});

  final String label;
  final double height;

  /// Room left and right of the label.
  final double padding;

  /// Destination opened when pressed.
  final String url;

  @override
  Widget build(BuildContext context) {
    final t = RehlswTheme.textOf(context);
    final radius = _radiusOf(context, RehlswTheme.metricsOf(context).radiusButton);
    return Semantics(
      container: true,
      button: true,
      // the label of the text inside would be said a second time
      excludeSemantics: true,
      label: tr(label),
      onTap: () => openDesktopApp(url),
      child: Interactive(
        cursor: SystemMouseCursors.click,
        onTap: () => openDesktopApp(url),
        builder: (context, s) => Container(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: padding),
          decoration: BoxDecoration(
            color: s == Pointer.rest ? DesktopAppBlue.fill : DesktopAppBlue.hover,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Center(
            widthFactor: 1,
            // a low button (the 2003 title bar) has no room for the line of the body text
            child: Label(label, style: height <= 19 ? t.secondary : t.body, color: DesktopAppBlue.ink, ellipsis: true),
          ),
        ),
      ),
    );
  }
}

/// The mark of a game in the picker whose servers only the desktop app lists.
class DesktopTag extends StatelessWidget {
  const DesktopTag({super.key, required this.color});

  /// The text colour of its row.
  final Color color;

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    return Container(
      // the line of its text fits whole
      height: m.px(16),
      padding: EdgeInsets.symmetric(horizontal: m.px(5)),
      decoration: BoxDecoration(
        color: DesktopAppBlue.mark.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(_radiusOf(context, 3)),
      ),
      child: Center(
        widthFactor: 1,
        child: Label('Desktop', style: RehlswTheme.textOf(context).secondary, color: color),
      ),
    );
  }
}

/// In place of the rows of a game a page cannot list: what is missing there and where the desktop app is.
class DesktopAppNotice extends StatelessWidget {
  const DesktopAppNotice({super.key, this.game = '', this.icon = '', this.headline, this.body, this.lead, this.inView = true});

  /// The game as the window names it, '' when there is none.
  final String game;

  /// Its [GameIcon].
  final String icon;

  /// Optional headline overriding the default game or live-queries text.
  final String? headline;

  /// Optional explanation below the headline (empty string omits the paragraph).
  final String? body;

  /// Optional leading icon widget when [icon] is not used.
  final Widget? lead;

  /// Keeps the notice centred inside the visible scroll slice of a narrow stage.
  final bool inView;

  static const String _defaultBody =
      'Web browsers cannot send direct UDP queries to game servers. Download the Windows or Linux desktop app for live browsing, ping, RCON, and LAN.';

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    // the grey of the 2003 look is too faint for a text to be read
    final ink = c.kit != null ? c.text : c.textSecondary;
    final head = headline ?? (game.isEmpty ? needsDesktopText : '$game requires the desktop app');
    final detail = body ?? _defaultBody;
    final content = LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(m.px(16)),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: m.px(420)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(key: const ValueKey<String>('desktop-notice:mark'), width: m.px(32), height: 3, color: DesktopAppBlue.mark),
                    SizedBox(height: m.px(14)),
                    if (lead != null) ...<Widget>[lead!, SizedBox(height: m.px(8))] else if (GameIcon.exists(icon)) ...<Widget>[GameIcon(icon), SizedBox(height: m.px(8))],
                    PText(
                      head,
                      key: const ValueKey<String>('desktop-notice:headline'),
                      textAlign: TextAlign.center,
                      style: t.body.copyWith(color: c.text, fontSize: m.px(16), height: 1.25, fontWeight: FontWeight.w700),
                    ),
                    if (detail.isNotEmpty) ...<Widget>[
                      SizedBox(height: m.px(8)),
                      PText(
                        detail,
                        textAlign: TextAlign.center,
                        style: t.body.copyWith(color: ink, fontSize: m.px(13), height: 1.4),
                      ),
                    ],
                    SizedBox(height: m.px(16)),
                    DesktopAppButton(
                      'Download reHLSW on GitHub',
                      key: const ValueKey<String>('desktop-notice:download'),
                      height: m.px(28),
                      padding: m.px(14),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final stage = inView ? WebStageScope.maybeOf(context)?.stage : null;
    // a small page shows a part of the window: the notice stands in the middle of that part
    return stage == null ? content : _InView(stage: stage, keep: m.px(200), child: content);
  }
}

/// Keeps [child] in the part of a scrolled window that is in view, never narrower than [keep].
class _InView extends StatefulWidget {
  const _InView({required this.stage, required this.keep, required this.child});

  final WebStageState stage;
  final double keep;
  final Widget child;

  @override
  State<_InView> createState() => _InViewState();
}

class _InViewState extends State<_InView> {
  /// Width of the window left and right of this part. Known after the first layout.
  double _before = 0, _after = 0;

  void _measure(Duration _) {
    if (!mounted) {
      return;
    }
    final own = context.findRenderObject();
    if (own is! RenderBox || !own.hasSize) {
      return;
    }
    final view = widget.stage.view, hidden = widget.stage.hiddenX.value;
    final left = own.localToGlobal(Offset.zero).dx;
    final before = left - view.left + hidden.left, after = view.right + hidden.right - left - own.size.width;
    if ((before - _before).abs() > 0.5 || (after - _after).abs() > 0.5) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // where this part lies is known when the frame is laid out
      WidgetsBinding.instance.addPostFrameCallback(_measure);
      return ValueListenableBuilder<({double left, double right})>(
        valueListenable: widget.stage.hiddenX,
        builder: (context, hidden, child) {
          final room = math.max(0.0, box.maxWidth - widget.keep);
          final left = math.min(room, math.max(0.0, hidden.left - _before));
          final right = math.min(room - left, math.max(0.0, hidden.right - _after));
          return Padding(padding: EdgeInsets.only(left: left, right: right), child: child);
        },
        child: widget.child,
      );
    },
  );
}

/// The hint of a table the page cannot fill ([needsDesktopQueriesNote]): its marked words are a link to the desktop
/// app, by mouse and by keyboard.
class DesktopQueryHint extends StatefulWidget {
  const DesktopQueryHint({super.key, this.style, this.align = TextAlign.center});

  /// The text style, null for the dim body text of the look.
  final TextStyle? style;
  final TextAlign align;

  @override
  State<DesktopQueryHint> createState() => _DesktopQueryHintState();
}

class _DesktopQueryHintState extends State<DesktopQueryHint> {
  late final TapGestureRecognizer _tap;
  bool _hover = false;
  bool _focus = false;

  static void _open() => openDesktopApp(desktopAppUrl);

  @override
  void initState() {
    super.initState();
    _tap = TapGestureRecognizer()..onTap = _open;
  }

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  void _over(bool v) {
    if (mounted && v != _hover) {
      setState(() => _hover = v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final text = trMarked(needsDesktopQueriesNote);
    final base = widget.style ?? t.body.copyWith(color: c.textMuted);
    // the colour the table lies on, and a blue that reads on it in every look
    final link = DesktopAppBlue.linkOn(Color.alphaBlend(c.list, c.content));
    final lit = _hover || _focus;
    return KeyTap(
      onTap: _open,
      onFocus: (v) => setState(() => _focus = v),
      child: Semantics(
        link: true,
        excludeSemantics: true,
        label: '${text.before}${text.marked}${text.after}',
        onTap: _open,
        child: PText.rich(
          TextSpan(
            children: <InlineSpan>[
              TextSpan(text: text.before),
              if (text.marked.isNotEmpty)
                TextSpan(
                  text: text.marked,
                  recognizer: _tap,
                  mouseCursor: SystemMouseCursors.click,
                  onEnter: (_) => _over(true),
                  onExit: (_) => _over(false),
                  style: TextStyle(
                    color: lit ? Color.lerp(link, c.text, 0.4) : link,
                    decoration: TextDecoration.underline,
                    decorationColor: lit ? Color.lerp(link, c.text, 0.4) : link,
                  ),
                ),
              TextSpan(text: text.after),
            ],
          ),
          key: const ValueKey<String>('desktop-query-hint'),
          textAlign: widget.align,
          style: base,
        ),
      ),
    );
  }
}
