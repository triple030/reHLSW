import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../../core/clipboard.dart';
import '../../core/desktop.dart' show DesktopPlatform;
import '../../core/host_bridge.dart' show gameActionSys, gameFolder, openGameFolder;
import '../../core/lang.dart' show Lang, tr;
import '../../core/mono.dart';
import '../../core/traffic.dart' show grouped;
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart';
import '../classic/px_paint.dart';
import '../host_ui_bridge.dart' show showLauncherChoice, showVersionQuestion;
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart' show HoverTip, MenuEntry, showMenuAt;
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../widgets/two_lines.dart';
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import 'server_list.dart';

/// A dialog over the window: content on the dialog grey, footer band, buttons right; Escape or a click outside is [dismiss].
Future<T> showJoinDialog<T>(
  BuildContext context, {
  required String name,
  required double width,
  double? height,
  Size? minSize,
  required Widget Function(BuildContext context, void Function(T value) done) body,
  required List<Widget> Function(BuildContext context, void Function(T value) done) footer,
  Widget Function(BuildContext context, void Function(T value) done)? footerLeft,
  required T dismiss,
  bool inDialogWindow = false,
  bool dismissOnScrim = true,
}) {
  final metrics = RehlswTheme.metricsOf(context);
  // A window narrower than the dialog (the Games window), or a resizable dialog: the dialog gets its own window in the
  // middle of the screen.
  final hosted = DialogHost.of(context);
  final room = MediaQuery.maybeOf(context)?.size.width ?? double.infinity;
  if (dialogWindows && NativeWindow.multiWindow && !hosted && !inDialogWindow && (minSize != null || room < metrics.px(width) + 100)) {
    var out = dismiss;
    return runInDialogWindow(
      context,
      title: name,
      size: Size(width, height ?? 170),
      minSize: minSize,
      run: (host) async {
        out = await showJoinDialog<T>(
          host,
          name: name,
          width: width,
          height: height,
          minSize: minSize,
          body: body,
          footer: footer,
          footerLeft: footerLeft,
          dismiss: dismiss,
          inDialogWindow: true,
          dismissOnScrim: dismissOnScrim,
        );
      },
    ).then((_) => out);
  }
  final overlay = Overlay.of(context);
  final result = Completer<T>();
  Size? sized;
  late OverlayEntry e;
  // a double click answers twice before the next frame (e.mounted is still true then)
  var open = true;
  void done(T v) {
    if (open) {
      open = false;
      if (e.mounted) {
        e.remove();
        e.dispose();
      }
      if (sized != null && context.mounted) {
        DialogHost.closed(context, sized!);
      }
    }
    if (!result.isCompleted) {
      result.complete(v);
    }
  }

  e = OverlayEntry(
    // 13 S28a: the theme of the opener as it is now
    builder: (_) => DialogHost.carry(
      context,
      OpenerTheme(
        from: context,
        listExtra: false,
        smooth: true,
        child: Builder(
          builder: (ctx) {
            final c = RehlswTheme.of(ctx);
            final m = RehlswTheme.metricsOf(ctx);
            final t = RehlswTheme.textOf(ctx);
            // the Original looks: the old dialog (13 S97e, S98g)
            final old = oldLook(ctx);
            final px = old != null;
            final fill = hosted && (minSize != null || DialogHost.resizableOf(ctx));
            final onMax = fill ? () => unawaited(NativeWindow.of(ctx).toggleMaximize()) : null;
            // 13 S52j: reHLSW and Retro in their own window under a title bar (2003 draws the old dialog's bar).
            final bar = hosted && !px;
            final bodyChild = body(ctx, done);
            final scrollBody = !fill && !hosted;
            final dialogInner = px
                ? Dialog2003(
                    look: old,
                    title: name,
                    hosted: hosted,
                    fill: fill,
                    onClose: () => done(dismiss),
                    onMaximize: onMax,
                    body: bodyChild,
                    left: footerLeft?.call(ctx, done),
                    right: footer(ctx, done),
                  )
                : Column(
                    mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (bar) ColoredBox(color: c.frame, child: TitleBar(title: name, onClose: () => done(dismiss), onMaximize: onMax, draggable: true, closeOnly: fill)),
                      // the title bar tells the title: the body does not say it again (13 S100h)
                      if (fill)
                        Expanded(child: bar ? _Caption(title: name, child: bodyChild) : bodyChild)
                      else if (scrollBody)
                        Flexible(
                          child: SingleChildScrollView(
                            child: bar ? _Caption(title: name, child: bodyChild) : bodyChild,
                          ),
                        )
                      else
                        (bar ? _Caption(title: name, child: bodyChild) : bodyChild),
                      Container(
                        constraints: BoxConstraints(minHeight: m.heightDialogFooter),
                        color: c.sidebar,
                        padding: EdgeInsets.symmetric(horizontal: m.px(18), vertical: m.px(8)),
                        child: Center(
                          child: SizedBox(
                            width: double.infinity,
                            child: WrapBar(
                              alignment: footerLeft == null ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
                              spacing: m.px(8),
                              runSpacing: m.px(6),
                              children: <Widget>[
                                if (footerLeft != null) footerLeft(ctx, done),
                                WrapBar.inner(
                                  spacing: m.px(8),
                                  runSpacing: m.px(6),
                                  children: footer(ctx, done),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
            final targetW = px ? (name == 'Server password' ? 380.0 : width) : m.px(width);
            return DefaultTextStyle(
              style: t.body.copyWith(color: c.text),
              child: ModalKeys(
                onKey: (k) {
                  if (k is KeyDownEvent && k.logicalKey == LogicalKeyboardKey.escape) {
                    done(dismiss);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: LayoutBuilder(
                  builder: (ctx, vp) {
                    final boxW = fill
                        ? null
                        : (hosted || !vp.maxWidth.isFinite ? targetW : math.min(targetW, math.max(120.0, vp.maxWidth - 24)));
                    final maxH = fill || hosted || !vp.maxHeight.isFinite
                        ? double.infinity
                        : math.max(120.0, vp.maxHeight - 24);
                    final box = Container(
                      key: ValueKey<String>('join-dialog:$name'),
                      width: boxW,
                      constraints: maxH.isFinite ? BoxConstraints(maxHeight: maxH) : null,
                      decoration: hosted || px
                          ? BoxDecoration(color: c.content)
                          : BoxDecoration(
                              color: c.content,
                              borderRadius: BorderRadius.circular(m.px(8)),
                              boxShadow: dialogShadows(c),
                            ),
                      clipBehavior: px ? Clip.none : Clip.antiAlias,
                      child: dialogInner,
                    );
                    return Stack(
                      children: <Widget>[
                        if (!hosted) Positioned.fill(child: ModalScrim(onTap: dismissOnScrim ? () => done(dismiss) : () {})),
                        if (fill)
                          Positioned.fill(child: box)
                        else
                          _DialogPlace(
                            hosted: hosted,
                            child: ReportSize(
                              // in its own window: the window takes the dialog's size
                              onSize: (size) {
                                if (open && hosted && size != sized && context.mounted) {
                                  if (sized != null) {
                                    DialogHost.closed(context, sized!);
                                  }
                                  sized = size;
                                  DialogHost.opened(context, size);
                                }
                              },
                              child: WindowPopIn(
                                enabled: RehlswTheme.smoothOf(ctx) && !hosted,
                                dialog: true,
                                child: box,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            );
        },
      ),
    ),
    ),
  );
  overlay.insert(e);
  return result.future;
}

/// Where a join dialog stands: in the middle of the window it is over; in a window of its own at the top, measured at
/// its natural height (not the window's), so the window takes the whole dialog (13 S52c).
class _DialogPlace extends StatelessWidget {
  const _DialogPlace({required this.hosted, required this.child});

  final bool hosted;
  final Widget child;

  @override
  Widget build(BuildContext context) => hosted
      ? Align(
          alignment: Alignment.topCenter,
          child: OverflowBox(alignment: Alignment.topCenter, minHeight: 0, maxHeight: double.infinity, child: child),
        )
      : Align(alignment: Alignment.center, child: child);
}

/// The text of the tray notice (13 S43a).
const String trayNoticeText = 'reHLSW keeps running in the notification area. Right-click its icon to open or quit it.';

/// The tray notice after a close by the close button (13 S43a): its own window in the middle of the screen, the check box
/// "Don't show this dialog again" ticked from the start. Close gives the box; Esc or the title bar close give null.
Future<bool?> showTrayNotice(BuildContext context) async {
  bool? out;
  await runInDialogWindow(
    context,
    title: 'reHLSW',
    size: const Size(346, 260),
    modal: false,
    run: (host) async {
      var dontShow = true;
      out = await showJoinDialog<bool?>(
        host,
        name: 'reHLSW',
        width: 346,
        dismiss: null,
        body: (ctx, done) => _EscFocus(
          onEscape: () => done(null),
          child: StatefulBuilder(
            builder: (ctx, set) => _Head(
              title: 'reHLSW',
              sub: trayNoticeText,
              icon: null,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const SizedBox(height: 10),
                  const Center(child: TrayPicture(key: ValueKey<String>('tray-notice:picture'))),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: isPx2003(ctx)
                        ? PxCheck(
                            "Don't show this dialog again",
                            key: const ValueKey<String>('tray-notice:dont-show'),
                            checked: dontShow,
                            onChanged: (v) => set(() => dontShow = v),
                          )
                        : CheckLabel(
                            "Don't show this dialog again",
                            key: const ValueKey<String>('tray-notice:dont-show'),
                            checked: dontShow,
                            onChanged: (v) => set(() => dontShow = v),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        footer: (ctx, done) => [_button('Close', () => done(dontShow), primary: true)],
      );
    },
  );
  return out;
}

/// The picture of the tray notice: olive 2003 illustration in 2003 Original, theme-matched monochrome in modern skins.
class TrayPicture extends StatelessWidget {
  const TrayPicture({super.key});

  // a picture of whole pixels: on whole device pixels wherever the dialog centres it (13 S22c)
  @override
  Widget build(BuildContext context) {
    final classic = oldLook(context) != null;
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return PixelSnap(
      loose: false,
      child: SizedBox(
        width: 222,
        height: 104,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: CustomPaint(
                painter: _TrayPainter(
                  classic: classic,
                  desktop: c.frame,
                  taskbar: c.sidebar,
                  border: c.separator,
                  arrow: c.textSecondary,
                  glyph: c.textMuted,
                ),
              ),
            ),
            if (classic) ...<Widget>[
              Positioned(left: 124, top: 83, width: 16, height: 16, child: Image.asset('pixel/logo-mark-16.png', filterQuality: FilterQuality.none)),
              const Positioned(
                left: 152,
                top: 85,
                child: Text('10:41 AM', style: TextStyle(fontFamily: 'Tahoma', fontSize: 11, color: Color(0xFF000000), height: 1)),
              ),
            ] else ...<Widget>[
              Positioned(
                left: 124,
                top: 83,
                width: 16,
                height: 16,
                child: LogoMark(head: c.text, nine: c.textSecondary),
              ),
              Positioned(
                left: 152,
                top: 85,
                child: Text(
                  '10:41 AM',
                  style: TextStyle(fontFamily: t.secondary.fontFamily, fontSize: 11, color: c.text, height: 1),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TrayPainter extends CustomPainter {
  const _TrayPainter({
    required this.classic,
    required this.desktop,
    required this.taskbar,
    required this.border,
    required this.arrow,
    required this.glyph,
  });

  final bool classic;
  final Color desktop;
  final Color taskbar;
  final Color border;
  final Color arrow;
  final Color glyph;

  @override
  void paint(Canvas canvas, Size size) {
    void fillColor(double x, double y, double w, double h, Color col) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = col);
    if (classic) {
      void fill(double x, double y, double w, double h, int argb) => fillColor(x, y, w, h, Color(argb));
      // gradient from dark to light, left to right
      for (var x = 0; x < 222; x++) {
        final t = x / 221.0;
        final r = (0x4C + (0x84 - 0x4C) * t).floor(), g = (0x58 + (0x90 - 0x58) * t).floor(), b = (0x44 + (0x7E - 0x44) * t).floor();
        fill(x.toDouble(), 0, 1, 78, 0xFF000000 | r << 16 | g << 8 | b);
      }
      // arrow down
      fill(132, 18, 4, 28, 0xFFA0AA95);
      for (var i = 0; i < 12; i++) {
        fill(125.0 + i, 38.0 + i, 18.0 - 2 * i, 1, 0xFFA0AA95);
      }
      // task bar, raised
      fill(100, 78, 122, 26, 0xFFD4D0C8);
      fill(100, 78, 122, 1, 0xFFFFFFFF);
      fill(100, 78, 1, 26, 0xFFFFFFFF);
      fill(100, 103, 122, 1, 0xFF404040);
      fill(221, 78, 1, 26, 0xFF404040);
      fill(108, 85, 10, 12, 0xFFFFD800);
      fill(108, 88, 4, 6, 0xFF282E22);
      return;
    }
    // Modern neutral desktop and taskbar
    fillColor(0, 0, size.width, size.height, desktop);
    fillColor(0, 0, size.width, 1, border);
    fillColor(0, 0, 1, size.height, border);
    fillColor(0, size.height - 1, size.width, 1, border);
    fillColor(size.width - 1, 0, 1, size.height, border);
    // Arrow pointing down to the tray icon
    fillColor(130, 18, 4, 28, arrow);
    for (var i = 0; i < 10; i++) {
      fillColor(123.0 + i, 42.0 + i, 18.0 - 2 * i, 1, arrow);
    }
    // Taskbar strip at bottom right
    fillColor(100, 78, 121, 25, taskbar);
    fillColor(100, 78, 121, 1, border);
    fillColor(100, 78, 1, 25, border);
    // Subtle neutral chevron / neighbor tray glyph
    fillColor(109, 89, 7, 1, glyph);
    fillColor(110, 91, 5, 1, glyph);
    fillColor(111, 93, 3, 1, glyph);
  }

  @override
  bool shouldRepaint(_TrayPainter old) =>
      old.classic != classic ||
      old.desktop != desktop ||
      old.taskbar != taskbar ||
      old.border != border ||
      old.arrow != arrow ||
      old.glyph != glyph;
}

/// Default GitHub releases page opened when manual download is required (Linux and Windows Portable).
const String updateReleasesPageUrl = 'https://github.com/triple030/reHLSW/releases/latest';

/// Resolves the browser release page URL for [info]: rewrites GitHub release asset URLs to the matching tag page so
/// portable ZIP and Linux builds see all release files, keeps other HTTPS URLs, or falls back safely.
String updateReleasePageUrl(plat.UpdateInfo info) {
  final u = Uri.tryParse(info.url.trim());
  if (u != null && u.scheme.toLowerCase() == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty) {
    final host = u.host.toLowerCase();
    final segs = u.pathSegments;
    if (host == 'github.com' && segs.length >= 4 && segs[2] == 'releases') {
      if (segs[3] == 'download' && segs.length >= 5 && segs[4].isNotEmpty) {
        return 'https://github.com/${segs[0]}/${segs[1]}/releases/tag/${segs[4]}';
      }
      if (segs[3] == 'latest') {
        return 'https://github.com/${segs[0]}/${segs[1]}/releases/latest';
      }
    }
    if (host != 'example.invalid') {
      return u.toString();
    }
  }
  return updateReleasesPageUrl;
}

/// 14 U39: the Update offer: "reHLSW V is available.", what is installed and the size, buttons "Update now" and "Later";
/// true for Update now. A version that did not start last time says so (U31). Portable and Linux builds (canReplace == false)
/// show the manual download note with a GitHub release link button and Close.
Future<bool> showUpdateOffer(
  BuildContext context,
  plat.UpdateInfo info,
  String current, {
  bool badBefore = false,
  bool canReplace = true,
  void Function(String url)? onOpenReleasePage,
}) => showJoinDialog<bool>(
  context,
  name: plat.UpdateFlow.title,
  width: 420,
  dismiss: false,
  body: (ctx, done) {
    final old = oldLook(ctx);
    final c = RehlswTheme.of(ctx);
    final t = RehlswTheme.textOf(ctx);
    return _EscFocus(
      onEscape: () => done(false),
      child: _Head(
        title: plat.UpdateFlow.title,
        sub: [
          plat.UpdateFlow.available(info.version),
          plat.UpdateFlow.youHave(current, plat.UpdateFlow.sizeText(info.size)),
          if (badBefore) plat.UpdateFlow.badVersionLine,
        ].join('\n'),
        icon: null,
        child: canReplace
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: old != null
                    ? OldLines(plat.UpdateFlow.folderProgram, look: old, size: 11, color: OldInk.of(ctx, old).dim)
                    : PText(plat.UpdateFlow.folderProgram, style: t.secondary.copyWith(color: c.textMuted)),
              ),
      ),
    );
  },
  footer: (ctx, done) => [
    _button(canReplace ? plat.UpdateFlow.buttons[1] : 'Close', () => done(false)),
    if (canReplace) _button(plat.UpdateFlow.buttons[0], () => done(true), primary: true),
    if (!canReplace)
      _button('GitHub release', () => (onOpenReleasePage ?? DesktopPlatform.current.openHttpsUrl)(updateReleasePageUrl(info)), primary: true),
  ],
);

/// The hint's sentence (05 L24cc): one server in the singular, thousands with a comma.
String steamKeyHintText(int found) =>
    '${found == 1 ? '1 server' : '${grouped(found)} servers'} found using community master servers. Official Steam lists are optional: add a Steam Web API key or a static feed URL in Settings.';

const String _steamKeyHintNote =
    'Sent only to api.steampowered.com for GetServerList. Windows uses DPAPI, Linux uses a 0600 file (not an OS keyring), or choose session-only mode. Revoke anytime on Steam.';

/// The Steam Web API key hint (05 L24c, old `SteamKeyHintWindow`): true for Set up key.
Future<bool> showSteamKeyHint(BuildContext context, int found) => showJoinDialog<bool>(
  context,
  name: 'Steam Web API key',
  width: 420,
  dismiss: false,
  body: (ctx, done) {
    final text = steamKeyHintText(found);
    if (isPx2003(ctx)) {
      final s = S3.of(ctx);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CustomPaint(size: const Size(34, 34), painter: InfoBadge(s.gold, const Color(0xFF3A3F2E))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              key: const ValueKey<String>('steam-key-hint'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                PxLines('Find all Steam servers', color: s.gold),
                const SizedBox(height: 8),
                PxLines(text, color: s.base),
                const SizedBox(height: 8),
                PxLines(_steamKeyHintNote, size: 11, color: s.dim),
              ],
            ),
          ),
        ],
      );
    }
    final c = RehlswTheme.of(ctx);
    final t = RehlswTheme.textOf(ctx);
    return _Head(
      key: const ValueKey<String>('steam-key-hint'),
      title: 'Find all Steam servers',
      sub: text,
      icon: null,
      child: Padding(padding: const EdgeInsets.only(top: 6), child: PText(_steamKeyHintNote, style: t.secondary.copyWith(color: c.textMuted))),
    );
  },
  footer: (ctx, done) => [
    _button('Not now', () => done(false)),
    _button('Set up key', () => done(true), primary: true),
  ],
);

/// A round info mark: a disc with a dark "i".
class InfoBadge extends CustomPainter {
  InfoBadge(this.disc, this.ink);

  final Color disc, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.shortestSide, c = d / 2;
    canvas.drawCircle(Offset(c, c), c - 0.5, Paint()..color = disc);
    final p = Paint()..color = ink;
    canvas.drawCircle(Offset(c, d * 0.29), d * 0.075, p);
    canvas.drawLine(
      Offset(c, d * 0.45),
      Offset(c, d * 0.72),
      Paint()
        ..color = ink
        ..strokeWidth = d * 0.13
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(InfoBadge old) => old.disc != disc || old.ink != ink;
}

/// Takes the keyboard when it shows (a dialog opened at the start, while the window behind holds the focus): Esc closes.
class _EscFocus extends StatefulWidget {
  const _EscFocus({required this.onEscape, required this.child});

  final VoidCallback onEscape;
  final Widget child;

  @override
  State<_EscFocus> createState() => _EscFocusState();
}

class _EscFocusState extends State<_EscFocus> {
  final FocusNode _node = FocusNode(debugLabel: 'dialog escape');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _node.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    onKeyEvent: (n, k) {
      if (k is KeyDownEvent && k.logicalKey == LogicalKeyboardKey.escape) {
        widget.onEscape();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: widget.child,
  );
}

/// Keys of a dialog's body on a focus of the dialog's own scope, taken when it shows. Not a scope of its own (that
/// would hold Tab inside the body, 13 S56a): Tab reaches the buttons of the footer.
class _BodyKeys extends StatefulWidget {
  const _BodyKeys({required this.onKey, required this.child});

  final KeyEventResult Function(KeyEvent e) onKey;
  final Widget child;

  @override
  State<_BodyKeys> createState() => _BodyKeysState();
}

class _BodyKeysState extends State<_BodyKeys> {
  final FocusNode _node = FocusNode(debugLabel: 'dialog body keys');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _node.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(focusNode: _node, onKeyEvent: (n, k) => widget.onKey(k), child: widget.child);
}

Widget _button(String label, VoidCallback? on, {bool primary = false}) => Builder(
  key: ValueKey<String>('join-button:$label'),
  builder: (context) => oldLook(context) != null
      ? OldButton(label, look: oldLook(context)!, isDefault: primary, onTap: on)
      : SkinButton(label: label, kind: primary ? ButtonKind.primary : ButtonKind.subtle, minWidth: primary ? 82 : 66, onTap: on),
);

/// The frame of a 2003 Original dialog (13 S97e): the old dialog window, title bar, content inset 20, 40, 20, 16, the
/// buttons 20 px under the content, the default button first.
class Dialog2003 extends StatelessWidget {
  const Dialog2003({super.key, required this.title, required this.hosted, required this.onClose, this.onMaximize, required this.body, this.left, required this.right, this.look = '2003', this.fill = false});

  /// '2003' Original look.
  final String? look;

  final String title;
  final bool hosted;
  final bool fill;
  final VoidCallback onClose;
  final VoidCallback? onMaximize;
  final Widget body;
  final Widget? left;
  final List<Widget> right;

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    // the default button stands first, as in the old dialogs
    final buttons = <Widget>[...right.reversed];
    final scrollBody = !fill && !hosted;
    final inner = Padding(
      padding: EdgeInsets.fromLTRB(20, math.max(0, 40 - m.heightTitleBar), 20, 16),
      child: Column(
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (fill)
            Expanded(child: body)
          else if (scrollBody)
            Flexible(child: SingleChildScrollView(child: body))
          else
            body,
          const SizedBox(height: 20),
          // the buttons in one row; where they do not fit (the largest text step, 13 S34) they go under each other
          // at the right, never over the edge
          WrapBar(
            alignment: left == null ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
            spacing: left == null ? 0 : 8,
            children: <Widget>[
              ?left,
              WrapBar.inner(children: buttons),
            ],
          ),
        ],
      ),
    );
    final content = Column(
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TitleBar(title: title, onClose: onClose, onMaximize: onMaximize, draggable: hosted),
        if (fill)
          Expanded(child: inner)
        else if (scrollBody)
          Flexible(child: inner)
        else
          inner,
      ],
    );
    if (hosted) {
      return content;
    }
    final s = S3.of(context);
    // inside another window (check runs): the window's own raised bevel
    return Stack(
      children: <Widget>[
        content,
        Positioned.fill(
          child: IgnorePointer(
            child: PxCanvas(sig: s, paint: (canvas, size) => Px.bevel(canvas, Offset.zero & size, s, raised: true)),
          ),
        ),
      ],
    );
  }
}

/// The windows of the join flow (07): questions, Server password (window 07), Choose a version (window 06), notes.
class AppJoinUi implements JoinUi {
  AppJoinUi(this.context, {required this.iconOf, this.entryIconOf, this.openFolder, this.removeEntry});

  /// The window's context (overlay and theme).
  final BuildContext Function() context;
  final String Function(String game) iconOf;

  /// The picture of one install of [game] in Choose a version (08 G19e: its own, never another install's); null: the
  /// game's.
  final String Function(String game, String entry)? entryIconOf;

  String _rowIcon(String game, JoinEntry e) {
    final g = e.gameKey.isEmpty ? game : (_nameOfKey?.call(e.gameKey) ?? game);
    final f = entryIconOf;
    return f == null ? iconOf(g) : f(g, e.id);
  }

  /// "Remember my choice" of How to start GAME? (GD2): the game name and direct or launcher (join.mode.KEY).
  void Function(String game, String mode)? rememberStart;

  static final RegExp _howToStart = RegExp(r'^How to start (.{1,120})\?$');

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    // the core's launcher question (07, join flow): its own window with "Remember my choice" (08 GD2)
    final how = _howToStart.firstMatch(title);
    if (how != null && buttons.length == 3 && buttons[0] == 'Directly' && buttons[1] == 'Launcher') {
      final r = await showLauncherChoice(context(), how.group(1)!);
      if (r == null) {
        return 'Cancel';
      }
      if (r.$2) {
        rememberStart?.call(how.group(1)!, r.$1 == 'Launcher' ? 'launcher' : 'direct');
      }
      return r.$1;
    }
    return _ask(title, text, buttons);
  }

  /// Version not supported (07 J13f): the buttons of the core and Remember my choice.
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) => showVersionQuestion(context(), title, text, buttons);

  Future<String> _ask(String title, String text, List<String> buttons) => showJoinDialog<String>(
    context(),
    name: title,
    width: 420,
    dismiss: 'Cancel',
    body: (ctx, done) => _Head(title: title, sub: text, icon: null),
    footer: (ctx, done) {
      final row = [for (var i = 0; i < buttons.length; i++) _button(buttons[i], () => done(buttons[i]), primary: i == 0)];
      // the old dialog lays its buttons out from the right (Dialog2003): given reversed, the default stands first (13 S98g)
      return oldLook(ctx) != null ? row.reversed.toList() : row;
    },
  );

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async {
    final field = TextEditingController();
    var save = saveTicked;
    try {
      return await showJoinDialog<PasswordReply?>(
        context(),
        name: 'Server password',
        width: 420,
        dismiss: null,
        dismissOnScrim: false,
        body: (ctx, done) {
          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          final old = oldLook(ctx);
          if (old != null) {
            final s = OldInk.of(ctx, old);
            return StatefulBuilder(
              builder: (ctx, set) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  OldLines('This server needs a password:', look: old, color: s.base),
                  OldLines(row.title.trim().isEmpty ? row.at : dialogName(row.title).replaceAll(RegExp(r'\s+'), ' ').trim(), look: old, size: 11, color: s.dim, maxLines: 1, raw: true),
                  const SizedBox(height: 4),
                  SkinField(
                    key: const ValueKey<String>('join-password'),
                    controller: field,
                    maxLength: 128,
                    autofocus: true,
                    heightPx: 22,
                    onSubmitted: (_) => done(PasswordReply(field.text, save)),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: CheckLabel('Save password', key: const ValueKey<String>('join-save'), checked: save, onChanged: (v) => set(() => save = v)),
                  ),
                ],
              ),
            );
          }
          return StatefulBuilder(
            builder: (ctx, set) => _Head(
              title: 'Server password',
              sub: 'This server needs a password:',
              icon: iconOf(row.game),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(height: m.px(4)),
                  Row(
                    children: <Widget>[
                      SkinIcon(RehlswIcon.lock, color: c.textSecondary),
                      SizedBox(width: m.px(4)),
                      Flexible(
                        child: Label(
                          row.title.trim().isEmpty ? row.at : row.title.replaceAll(RegExp(r'\s+'), ' ').trim(),
                          style: t.bodyBold,
                          color: c.text,
                          raw: true,
                        ),
                      ),
                      SizedBox(width: m.px(8)),
                      Label(row.at, style: t.secondary, color: c.textSecondary, raw: true),
                    ],
                  ),
                  SizedBox(height: m.px(8)),
                  // Readable on purpose (design window 07): the user sees what is typed.
                  SkinField(
                    key: const ValueKey<String>('join-password'),
                    controller: field,
                    maxLength: 128,
                    autofocus: true,
                    onSubmitted: (_) => done(PasswordReply(field.text, save)),
                  ),
                  SizedBox(height: m.px(8)),
                  CheckLabel('Save password', key: const ValueKey<String>('join-save'), checked: save, onChanged: (v) => set(() => save = v)),
                ],
              ),
            ),
          );
        },
        footer: (ctx, done) => [
          _button('Cancel', () => done(null)),
          _button('Connect', () => done(PasswordReply(field.text, save)), primary: true),
        ],
      );
    } finally {
      field.dispose();
    }
  }

  String _joinEntryFolder(JoinEntry? e) {
    if (e == null || e.exe.trim().isEmpty) {
      return '';
    }
    return gameFolder(
      LibraryEntry(id: e.id)
        ..exePath = e.exe.trim()
        ..workingDirectory = e.workDir.trim(),
    );
  }

  void _openEntryFolder(JoinEntry entry, String dir) {
    final f = openFolder;
    if (f != null) {
      final res = f(dir);
      if (res is Future<void>) {
        unawaited(res);
      }
      return;
    }
    final libEntry = LibraryEntry(id: entry.id)
      ..exePath = entry.exe.trim()
      ..workingDirectory = entry.workDir.trim();
    unawaited(openGameFolder(libEntry, gameActionSys).catchError((_) => ''));
  }

  /// [pickOnly] (08 G0g): Choose version... of the game menu: a choice that starts nothing and is always kept: the
  /// button reads OK and there is no Remember my choice.
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows, {bool pickOnly = false}) {
    final items = List<JoinEntry?>.of(rows);
    var remember = false;
    var pick = items.indexWhere((r) => r != null && !r.incompatible);
    if (pick < 0) {
      pick = items.indexWhere((r) => r != null);
    }
    _ChooseSortColumn? sortCol;
    var sortAsc = true;
    final selectedEntry = ValueNotifier<JoinEntry?>(pick >= 0 ? items[pick] : null);
    ScrollController? listCtl;
    var exeLabels = distinctExePaths([for (final r in items) r?.exe ?? '']);
    void selectIndex(int i) {
      pick = i;
      selectedEntry.value = i >= 0 && i < items.length ? items[i] : null;
    }

    String baseNote(JoinEntry e) => e.note.isNotEmpty
        ? e.note
        : (e.goldVersion.isNotEmpty ? e.goldVersion : (e.exe.isEmpty && e.steamAppId > 0 ? 'Steam' : ''));

    String rowNote(JoinEntry e) {
      var base = baseNote(e);
      final mod = modOfLaunch(e.launchOptions).trim();
      if (mod.isNotEmpty && !base.toLowerCase().contains(mod.toLowerCase())) {
        final sameKey = '${e.title.toLowerCase()}\n${base.toLowerCase()}';
        final collides = items.any(
          (o) =>
              o != null &&
              o.id != e.id &&
              '${o.title.toLowerCase()}\n${baseNote(o).toLowerCase()}' == sameKey &&
              modOfLaunch(o.launchOptions).trim().toLowerCase() != mod.toLowerCase(),
        );
        if (collides) {
          base = base.isEmpty ? mod : '$base ($mod)';
        }
      }
      if (!e.incompatible) {
        return base;
      }
      final tag = tr('(incompatible)');
      return base.isEmpty ? tag : '$base $tag';
    }

    ({double gameW, double verW, double fileW}) colWidths(double totalW) {
      final w = math.max(180.0, totalW);
      final verW = (w * 0.28).clamp(100.0, 250.0).floorToDouble();
      final gameW = (w * 0.39).clamp(110.0, math.max(110.0, w - verW - 70.0)).floorToDouble();
      final fileW = math.max(60.0, w - gameW - verW);
      return (gameW: gameW, verW: verW, fileW: fileW);
    }

    return showJoinDialog<(JoinEntry, bool)?>(
      context(),
      name: 'Choose a version',
      width: 640,
      height: 340,
      minSize: const Size(480, 240),
      dismiss: null,
      body: (ctx, done) => StatefulBuilder(
        builder: (ctx, set) {
          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          final fill = DialogHost.of(ctx) || DialogHost.resizableOf(ctx);
          void toggleSort(_ChooseSortColumn col) {
            set(() {
              final selectedId = pick >= 0 && pick < items.length ? items[pick]?.id : null;
              if (sortCol == col) {
                sortAsc = !sortAsc;
              } else {
                sortCol = col;
                sortAsc = true;
              }
              final labelById = <String, String>{
                for (var i = 0; i < items.length; i++)
                  if (items[i] != null) items[i]!.id: exeLabels[i],
              };
              int cmpText(String a, String b) {
                if (a.isEmpty && b.isEmpty) return 0;
                if (a.isEmpty) return 1;
                if (b.isEmpty) return -1;
                final r = compareNames(a, b);
                return sortAsc ? r : -r;
              }
              int cmpEntry(JoinEntry a, JoinEntry b) {
                int r;
                switch (col) {
                  case _ChooseSortColumn.game:
                    final g = compareGameNames(a.title, b.title);
                    r = sortAsc ? g : -g;
                  case _ChooseSortColumn.version:
                    r = cmpText(rowNote(a), rowNote(b));
                  case _ChooseSortColumn.file:
                    r = cmpText(labelById[a.id] ?? a.exe, labelById[b.id] ?? b.exe);
                }
                if (r != 0) return r;
                return compareJoinEntries(a, b);
              }
              var start = 0;
              while (start < items.length) {
                if (items[start] == null) {
                  start++;
                  continue;
                }
                var end = start;
                while (end < items.length && items[end] != null) {
                  end++;
                }
                final section = <JoinEntry>[for (var i = start; i < end; i++) items[i]!];
                section.sort(cmpEntry);
                for (var i = 0; i < section.length; i++) {
                  items[start + i] = section[i];
                }
                start = end;
              }
              exeLabels = distinctExePaths([for (final r in items) r?.exe ?? '']);
              if (selectedId != null) {
                selectIndex(items.indexWhere((e) => e?.id == selectedId));
              }
            });
          }

          void move(int d) {
            if (items.isEmpty) {
              return;
            }
            var i = pick;
            do {
              i += d;
            } while (i >= 0 && i < items.length && items[i] == null);
            if (i >= 0 && i < items.length) {
              set(() => selectIndex(i));
              // 07 J14c: the chosen row stays in view
              final to = i;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final ctl = listCtl;
                if (ctl == null || !ctl.hasClients) {
                  return;
                }
                var top = m.px(2);
                for (var j = 0; j < to; j++) {
                  top += m.rowList + m.px(items[j] == null ? 2 : 1);
                }
                final bottom = top + m.rowList + m.px(1);
                final view = ctl.position.viewportDimension;
                if (top < ctl.offset) {
                  ctl.jumpTo(top);
                } else if (bottom > ctl.offset + view) {
                  ctl.jumpTo(bottom - view);
                }
              });
            }
          }

          void removeItem(JoinEntry target) {
            final idx = items.indexWhere((x) => identical(x, target));
            if (idx < 0) {
              return;
            }
            final res = removeEntry?.call(target);
            if (res is Future<void>) {
              unawaited(res);
            }
            set(() {
              items.removeAt(idx);
              while (items.isNotEmpty && items.last == null) {
                items.removeLast();
              }
              for (var j = items.length - 2; j >= 0; j--) {
                if (items[j] == null && items[j + 1] == null) {
                  items.removeAt(j);
                }
              }
              exeLabels = distinctExePaths([for (final r in items) r?.exe ?? '']);
              var next = -1;
              for (var j = idx; j < items.length; j++) {
                if (items[j] != null) {
                  next = j;
                  break;
                }
              }
              if (next < 0) {
                for (var j = math.min(idx - 1, items.length - 1); j >= 0; j--) {
                  if (items[j] != null) {
                    next = j;
                    break;
                  }
                }
              }
              selectIndex(next);
            });
          }

          void openRowMenu(BuildContext menuCtx, int idx, Offset globalPos) {
            if (idx < 0 || idx >= items.length) {
              return;
            }
            final entry = items[idx];
            if (entry == null) {
              return;
            }
            final dir = _joinEntryFolder(entry);
            showMenuAt(
              menuCtx,
              globalPos,
              <MenuEntry>[
                MenuEntry(
                  'Open game folder',
                  key: const ValueKey<String>('choose-menu:Open game folder'),
                  enabled: dir.isNotEmpty,
                  onTap: dir.isEmpty ? null : () => _openEntryFolder(entry, dir),
                ),
                const MenuEntry.separator(),
                MenuEntry(
                  'Remove from list',
                  key: const ValueKey<String>('choose-menu:Remove from list'),
                  onTap: () => removeItem(entry),
                ),
              ],
            );
          }

          Widget oldHeaderCell(BuildContext ctx, _ChooseSortColumn col, Key key, String label, double width) {
            final look = oldLook(ctx)!;
            final s = S3.of(ctx);
            final sorted = sortCol == col;
            return SizedBox(
              width: width,
              height: 19,
              child: Interactive(
                key: key,
                cursor: SystemMouseCursors.click,
                onTap: () => toggleSort(col),
                builder: (_, st) => PxCanvas(
                  sig: (label, sorted, sortAsc, st == Pointer.pressed, width, s, Lang.changes.value),
                  size: Size(width, 19),
                  paint: (canvas, size) {
                    final b = Offset.zero & size;
                    Px.fill(canvas, s.window, 0, 0, b.width, b.height);
                    Px.bevel(canvas, b, s, raised: st != Pointer.pressed);
                    final arrowRoom = sorted ? 13.0 : 0.0;
                    final fitted = PxPaint.fit(look, label, math.max(8.0, b.width - 10 - arrowRoom), size: 11);
                    final tw = oldDraw(canvas, look, fitted, sorted ? s.gold : s.white, 5, 14, size: 11, raw: true);
                    if (sorted) {
                      final ax = (5 + tw + 4).floorToDouble();
                      if (ax + 7 <= b.width - 3) {
                        for (var r = 0; r < 4; r++) {
                          Px.fill(canvas, s.gold, ax + (sortAsc ? 3 - r : r), 7.0 + r, sortAsc ? 1.0 + 2 * r : 7.0 - 2 * r, 1);
                        }
                      }
                    }
                  },
                ),
              ),
            );
          }

          Widget oldChooseBox(BuildContext ctx) => LayoutBuilder(
            builder: (ctx, box) {
              final w = box.maxWidth.floorToDouble();
              final cols = colWidths(w);
              final fileW = math.max(40.0, w - cols.gameW - cols.verW);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: 19,
                    child: Row(
                      children: <Widget>[
                        oldHeaderCell(ctx, _ChooseSortColumn.game, const ValueKey<String>('choose-col:game'), 'Game', cols.gameW),
                        oldHeaderCell(ctx, _ChooseSortColumn.version, const ValueKey<String>('choose-col:version'), 'Version', cols.verW),
                        oldHeaderCell(ctx, _ChooseSortColumn.file, const ValueKey<String>('choose-col:file'), 'File', fileW),
                      ],
                    ),
                  ),
                  Expanded(
                    child: OldPanel(
                      look: oldLook(ctx)!,
                      key: const ValueKey<String>('choose-list'),
                      reveal: pick < 0 ? null : (y: 2.0 + pick * 20, h: 20.0),
                      contentHeight: (_) => 2.0 + items.length * 20 + 2,
                      builder: (context, pw) {
                        final look = oldLook(context)!;
                        final s = OldInk.of(context, look);
                        final s3 = S3.of(context);
                        final selection = s3.selection;
                        final onSel = s3.onSelection;
                        return Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) {
                            final i = ((e.localPosition.dy - 2) / 20).floor();
                            if (i < 0 || i >= items.length || items[i] == null) {
                              return;
                            }
                            if (e.buttons == kSecondaryMouseButton) {
                              _chooseDown = null;
                              set(() => selectIndex(i));
                              openRowMenu(context, i, e.position);
                              return;
                            }
                            if (e.buttons != kPrimaryMouseButton) {
                              return;
                            }
                            final now = monoNow();
                            final again = i == pick && _chooseDown != null && now - _chooseDown! < doubleClickTime;
                            _chooseDown = again ? null : now;
                            if (again) {
                              if (!items[i]!.incompatible) {
                                done((items[i]!, remember));
                              }
                            } else {
                              set(() => selectIndex(i));
                            }
                          },
                          child: Stack(
                            children: <Widget>[
                              Positioned.fill(
                                child: PxCanvas(
                                  sig: (
                                    pw,
                                    pick,
                                    cols.gameW,
                                    cols.verW,
                                    look,
                                    s,
                                    selection,
                                    onSel,
                                    Lang.changes.value,
                                    Object.hashAll(<Object?>[
                                      for (var i = 0; i < items.length; i++)
                                        (items[i]?.title, items[i]?.incompatible, items[i] == null ? null : rowNote(items[i]!), exeLabels[i]),
                                    ]),
                                  ),
                                  paint: (canvas, size) {
                                    for (var i = 0; i < items.length; i++) {
                                      final y = 2.0 + i * 20;
                                      final e = items[i];
                                      if (e == null) {
                                        Px.fill(canvas, s.dark, 6, y + 3, pw - 12, 1);
                                        Px.fill(canvas, s.light, 6, y + 4, pw - 12, 1);
                                        oldDraw(canvas, look, 'OTHER GAMES', s.gold, 7, y + 16, size: 10);
                                        continue;
                                      }
                                      final sel = i == pick;
                                      final dim = e.incompatible;
                                      if (sel) {
                                        Px.fill(canvas, selection, 2, y, pw - 4, 20);
                                      }
                                      final gameTextW = math.max(12.0, cols.gameW - 32);
                                      oldDraw(
                                        canvas,
                                        look,
                                        PxPaint.fit(look, e.title, gameTextW, raw: true),
                                        sel ? onSel : (dim ? s.dim : s.base),
                                        28,
                                        y + 14,
                                        raw: true,
                                      );
                                      final note = rowNote(e);
                                      if (note.isNotEmpty) {
                                        final verTextW = math.max(12.0, cols.verW - 10);
                                        oldDraw(
                                          canvas,
                                          look,
                                          PxPaint.fit(look, note, verTextW, size: 11, raw: true),
                                          sel ? onSel : s.dim,
                                          cols.gameW + 5,
                                          y + 14,
                                          size: 11,
                                          raw: true,
                                        );
                                      }
                                      if (exeLabels[i].isNotEmpty) {
                                        final ex = cols.gameW + cols.verW + 5;
                                        final room = pw - ex - 4;
                                        if (room > 12) {
                                          oldDraw(
                                            canvas,
                                            look,
                                            PxPaint.fit(look, exeLabels[i], room, raw: true),
                                            sel ? onSel : (dim ? s.dim : s.base),
                                            ex,
                                            y + 14,
                                            raw: true,
                                          );
                                        }
                                      }
                                    }
                                  },
                                ),
                              ),
                              for (var i = 0; i < items.length; i++)
                                if (items[i] != null)
                                  Positioned(
                                    key: ValueKey<String>('choose:${items[i]!.id}'),
                                    left: 7,
                                    top: 2.0 + i * 20 + 2,
                                    child: IgnorePointer(
                                      child: GameIcon(_rowIcon(game, items[i]!), opacity: items[i]!.incompatible ? 0.5 : 1.0),
                                    ),
                                  ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          );

          Widget sortHeaderCell({
            required _ChooseSortColumn col,
            required Key key,
            required String label,
            required double width,
            required double height,
            required bool last,
          }) {
            final sorted = sortCol == col;
            final kit = c.kit;
            if (kit != null) {
              return SizedBox(
                width: width,
                height: height,
                child: Interactive(
                  key: key,
                  cursor: SystemMouseCursors.click,
                  onTap: () => toggleSort(col),
                  builder: (ctx, state) {
                    final st = sorted
                        ? 'Sorted'
                        : (state == Pointer.rest ? 'Rest' : (state == Pointer.hover ? 'Hover' : 'Pressed'));
                    final pick = kit.pick('ListHeader', <String, String>{'State': st})!;
                    final text = pick.text(c, 'Label');
                    final style = text == null ? t.list : kitTextStyle(ctx, text, t.list);
                    return KitBox(
                      set: 'ListHeader',
                      pick: pick,
                      skip: const <String>{'sort arrow', 'arrow', 'px', 'Arrow'},
                      padding: const EdgeInsets.only(left: 6, right: 4),
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Label(
                              label,
                              style: style,
                              color: style.color ?? c.text,
                              ellipsis: true,
                              wholeWidth: false,
                            ),
                          ),
                          if (sorted) ...<Widget>[
                            const SizedBox(width: 4),
                            CustomPaint(
                              size: const Size(7, 4),
                              painter: _ChooseClassicSortArrow(ascending: sortAsc, color: c.accent),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              );
            }
            return SizedBox(
              width: width,
              height: height,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: Interactive(
                      key: key,
                      cursor: SystemMouseCursors.click,
                      onTap: () => toggleSort(col),
                      builder: (_, state) => Container(
                        color: state == Pointer.rest ? null : (state == Pointer.hover ? c.hover : c.selection),
                        padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: Label(
                                label,
                                style: sorted ? t.listBold : t.list,
                                color: sorted ? c.text : c.textSecondary,
                                ellipsis: true,
                                wholeWidth: false,
                              ),
                            ),
                            if (sorted) ...<Widget>[
                              SizedBox(width: m.px(4)),
                              SizedBox(
                                width: 10,
                                height: 10,
                                child: FittedBox(
                                  child: SkinIcon(
                                    sortAsc ? RehlswIcon.chevronUp : RehlswIcon.chevronDown,
                                    color: c.text,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!last)
                    Positioned(
                      left: width - 1,
                      top: 0,
                      width: 1,
                      bottom: 1,
                      child: ColoredBox(color: c.separator),
                    ),
                ],
              ),
            );
          }

          Widget modernChooseWell() {
            final classic = c.kit != null;
            final headerH = classic ? math.max(20.0, m.rowList + 2) : m.rowList + m.px(2);
            return ListWell(
              padding: EdgeInsets.zero,
              decoration: BoxDecoration(
                color: c.list,
                borderRadius: BorderRadius.circular(m.px(4)),
                border: classic ? null : Border.all(color: c.separator),
              ),
              child: ClipRRect(
                borderRadius: classic ? BorderRadius.zero : BorderRadius.circular(m.px(4)),
                child: LayoutBuilder(
                  builder: (ctx, box) {
                    final totalW = box.maxWidth;
                    final cols = colWidths(totalW);
                    final fileW = math.max(40.0, totalW - cols.gameW - cols.verW);
                    return Column(
                      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        SizedBox(
                          height: headerH,
                          child: Stack(
                            children: <Widget>[
                              if (!classic)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: 1,
                                  child: ColoredBox(color: c.separator),
                                ),
                              Row(
                                children: <Widget>[
                                  sortHeaderCell(
                                    col: _ChooseSortColumn.game,
                                    key: const ValueKey<String>('choose-col:game'),
                                    label: 'Game',
                                    width: cols.gameW,
                                    height: headerH,
                                    last: false,
                                  ),
                                  sortHeaderCell(
                                    col: _ChooseSortColumn.version,
                                    key: const ValueKey<String>('choose-col:version'),
                                    label: 'Version',
                                    width: cols.verW,
                                    height: headerH,
                                    last: false,
                                  ),
                                  sortHeaderCell(
                                    col: _ChooseSortColumn.file,
                                    key: const ValueKey<String>('choose-col:file'),
                                    label: 'File',
                                    width: fileW,
                                    height: headerH,
                                    last: true,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Flexible(
                          fit: fill ? FlexFit.tight : FlexFit.loose,
                          child: ScrollLane(
                            builder: (context, ctl) => ListView.builder(
                              controller: listCtl = ctl,
                              shrinkWrap: !fill,
                              padding: EdgeInsets.symmetric(vertical: m.px(2)),
                              itemCount: items.length,
                              itemBuilder: (ctx, i) {
                                final e = items[i];
                                if (e == null) {
                                  // The heading of the other entries: skipped by keys and clicks (J14).
                                  return SizedBox(
                                    key: const ValueKey<String>('choose:heading'),
                                    height: m.rowList + m.px(2),
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                      child: Row(
                                        children: <Widget>[
                                          Label('Other games', style: t.body, color: c.textSecondary),
                                          SizedBox(width: m.px(8)),
                                          Expanded(
                                            child: SizedBox(height: 1, child: ColoredBox(color: c.separator)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }
                                final sel = i == pick;
                                final dim = e.incompatible;
                                final exe = exeLabels[i];
                                final noteText = rowNote(e);
                                final rowWidget = Listener(
                                  key: ValueKey<String>('choose:${e.id}'),
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: (ev) {
                                    if (ev.buttons == kSecondaryMouseButton) {
                                      set(() => selectIndex(i));
                                      openRowMenu(ctx, i, ev.position);
                                    }
                                  },
                                  child: Interactive(
                                    onTap: () => set(() => selectIndex(i)),
                                    onDoubleTap: dim ? null : () => done((e, remember)),
                                    builder: (ctx, s) {
                                      Widget content(RehlswColors c) => Row(
                                        children: <Widget>[
                                          SizedBox(
                                            width: cols.gameW,
                                            child: Padding(
                                              padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                              child: Row(
                                                children: <Widget>[
                                                  GameIcon(_rowIcon(game, e), opacity: dim ? 0.5 : 1.0),
                                                  SizedBox(width: m.px(6)),
                                                  Expanded(
                                                    child: Label(
                                                      e.title,
                                                      key: ValueKey<String>('choose-title:${e.id}'),
                                                      style: t.body,
                                                      color: dim ? c.textMuted : c.text,
                                                      ellipsis: true,
                                                      raw: true,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: cols.verW,
                                            child: Padding(
                                              padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                              child: Label(
                                                noteText,
                                                key: ValueKey<String>('choose-note:${e.id}'),
                                                style: t.secondary,
                                                color: dim ? c.textMuted : c.textSecondary,
                                                ellipsis: true,
                                                raw: true,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Padding(
                                              padding: EdgeInsets.symmetric(horizontal: m.px(6)),
                                              child: Label(
                                                exe,
                                                key: ValueKey<String>('choose-exe:${e.id}'),
                                                style: t.secondary,
                                                color: dim ? c.textMuted : c.textSecondary,
                                                ellipsis: true,
                                                raw: true,
                                              ),
                                            ),
                                          ),
                                        ],
                                      );
                                      // a kit skin: the ListRow part, white text on the strong selection (13 S92)
                                      return kitRow(
                                            ctx,
                                            selected: sel,
                                            hover: s != Pointer.rest,
                                            height: m.rowList + m.px(1),
                                            padding: EdgeInsets.zero,
                                            child: content,
                                          ) ??
                                          Container(
                                            height: m.rowList + m.px(1),
                                            decoration: BoxDecoration(
                                              color: sel ? c.selection : (s == Pointer.rest ? null : c.hover),
                                              borderRadius: BorderRadius.circular(m.radiusRow),
                                            ),
                                            child: content(sel && strongSelection(c) ? onStrongSelection(c) : c),
                                          );
                                    },
                                  ),
                                );
                                if (dim && e.incompatReason.isNotEmpty) {
                                  return HoverTip(message: () => e.incompatReason, child: rowWidget);
                                }
                                return rowWidget;
                              },
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            );
          }

          final cur = pick >= 0 && pick < items.length ? items[pick] : null;
          final curIncompat = cur != null && cur.incompatible;
          final curReason = curIncompat ? cur.incompatReason : '';

          // the list's keys on a plain focus of the dialog's scope (13 S56a): Tab goes on to the buttons below
          return _BodyKeys(
            onKey: (k) {
              if (k is! KeyDownEvent) {
                return KeyEventResult.ignored;
              }
              if (k.logicalKey == LogicalKeyboardKey.arrowDown) {
                move(1);
              } else if (k.logicalKey == LogicalKeyboardKey.arrowUp) {
                move(-1);
              } else if (k.logicalKey == LogicalKeyboardKey.enter && pick >= 0 && pick < items.length && items[pick] != null) {
                if (!items[pick]!.incompatible) {
                  done((items[pick]!, remember));
                }
              } else {
                return KeyEventResult.ignored;
              }
              return KeyEventResult.handled;
            },
            child: _Head(
              title: 'Choose a version',
              sub: chooseQuestion(game),
              icon: iconOf(game),
              expand: fill,
              child: oldLook(ctx) != null
                  ? Column(
                      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const SizedBox(height: 4),
                        if (fill) Expanded(child: oldChooseBox(ctx)) else SizedBox(height: 179, child: oldChooseBox(ctx)),
                        if (curReason.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 6),
                          OldLines(
                            curReason,
                            key: const ValueKey<String>('choose:incompat-reason'),
                            look: oldLook(ctx)!,
                            size: 11,
                            color: OldInk.of(ctx, oldLook(ctx)!).dim,
                          ),
                        ],
                        const SizedBox(height: 8),
                        if (!pickOnly) Align(
                          alignment: Alignment.centerLeft,
                          child: CheckLabel(
                            'Remember my choice',
                            key: const ValueKey<String>('choose:remember'),
                            checked: curIncompat ? false : remember,
                            onChanged: curIncompat ? null : (v) => set(() => remember = v),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        SizedBox(height: m.px(8)),
                        if (fill)
                          Expanded(child: modernChooseWell())
                        else
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: m.px(174)),
                            child: modernChooseWell(),
                          ),
                        if (curReason.isNotEmpty) ...<Widget>[
                          SizedBox(height: m.px(6)),
                          PText(
                            curReason,
                            key: const ValueKey<String>('choose:incompat-reason'),
                            style: t.secondary.copyWith(color: c.textMuted),
                          ),
                        ],
                        SizedBox(height: m.px(8)),
                        if (!pickOnly) CheckLabel(
                          'Remember my choice',
                          key: const ValueKey<String>('choose:remember'),
                          checked: curIncompat ? false : remember,
                          onChanged: curIncompat ? null : (v) => set(() => remember = v),
                        ),
                      ],
                    ),
            ),
          );
        },
      ),
      footerLeft: (ctx, done) {
        Future<void> onChooseExe() async {
          final e = await chooseExe?.call(game);
          if (e != null) {
            done((e, false));
          }
        }

        final old = oldLook(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final chooseBtn = old != null
            ? OldButton('Choose executable...', look: old, key: const ValueKey<String>('join-button:Choose executable...'), onTap: onChooseExe)
            : SkinButton(key: const ValueKey<String>('join-button:Choose executable...'), label: 'Choose executable...', onTap: onChooseExe);
        final folderBtn = ValueListenableBuilder<JoinEntry?>(
          valueListenable: selectedEntry,
          builder: (ctx, sel, _) {
            final dir = _joinEntryFolder(sel);
            final onOpen = dir.isEmpty ? null : () => _openEntryFolder(sel!, dir);
            final oldNow = oldLook(ctx);
            return oldNow != null
                ? OldButton('Open game folder', look: oldNow, key: const ValueKey<String>('join-button:Open game folder'), onTap: onOpen)
                : SkinButton(key: const ValueKey<String>('join-button:Open game folder'), label: 'Open game folder', onTap: onOpen);
          },
        );
        return WrapBar.inner(
          spacing: old != null ? 8 : m.px(8),
          runSpacing: old != null ? 6 : m.px(6),
          children: <Widget>[chooseBtn, folderBtn],
        );
      },
      footer: (ctx, done) => [
        _button('Cancel', () => done(null)),
        ValueListenableBuilder<JoinEntry?>(
          valueListenable: selectedEntry,
          builder: (ctx, sel, _) => _button(
            pickOnly ? 'OK' : 'Start',
            sel == null || sel.incompatible ? null : () => done((sel, remember)),
            primary: true,
          ),
        ),
      ],
    ).whenComplete(selectedEntry.dispose);
  }

  Duration? _chooseDown;

  /// "Choose executable...": a checked program file for [game], or null.
  Future<JoinEntry?> Function(String game)? chooseExe;

  /// "Open game folder": opens [dir] in the file manager; null uses [openGameFolder] with [gameActionSys].
  FutureOr<void> Function(String dir)? openFolder;

  /// "Remove from list" of Choose a version: removes [entry] from the library without deleting game files.
  FutureOr<void> Function(JoinEntry entry)? removeEntry;

  /// Game name of a game key (icons of the entries).
  String? Function(String key)? _nameOfKey;
  set nameOfKey(String? Function(String key) f) => _nameOfKey = f;

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) => showJoinDialog<String?>(
    context(),
    name: title,
    width: 420,
    dismiss: null,
    body: (ctx, done) => _Head(title: title, sub: lines.join('\n'), icon: null),
    footer: (ctx, done) => [
      if (button != null) _button('Cancel', () => done(null)),
      _button(button ?? 'OK', () => done(button ?? 'OK'), primary: true),
    ],
  );

  @override
  void clipboard(String text) => unawaited(copyText(text));
}

/// Maximum number of Steam Workshop pages opened in one click from the Pre-Join Mod Dialog.
const int maxWorkshopPagesPerClick = 10;

/// Pre-Join Mod Dialog for Arma 3 and DayZ when required mods or Creator DLCs are not ready for direct launch.
Future<Arma3JoinDecision> showArma3ModDialog(
  BuildContext context, {
  required JoinRow row,
  required Arma3ModPlan plan,
  required bool nonStandardQport,
  required bool windows,
  FutureOr<bool> Function(String url)? openUrl,
}) {
  final launcherLabel = plan.isDayz ? 'Open in DayZ Launcher' : 'Open in Arma 3 Launcher';
  final hasModItems = plan.missingDlcs.isNotEmpty ||
      plan.missingWorkshop.isNotEmpty ||
      plan.downloadingWorkshop.isNotEmpty ||
      plan.outdatedWorkshop.isNotEmpty ||
      plan.unknownWorkshop.isNotEmpty ||
      plan.localMods.isNotEmpty;
  final title = plan.queryFailed
      ? 'Could not check server mods'
      : plan.parseUncertain
          ? 'Could not verify server mods'
          : (plan.transportTooLong && !hasModItems && !plan.modsCut)
              ? 'Too many mods for Steam URL'
              : 'Mods required';
  final sub = plan.queryFailed
      ? 'The server did not return its mod list. Direct join cannot verify which mods are required.'
      : plan.parseUncertain
          ? 'The server mod list could not be read reliably.'
          : (plan.modsCut && !hasModItems && !plan.transportTooLong)
              ? arma3CutModsNotice
              : (plan.transportTooLong && !hasModItems && !plan.modsCut)
                  ? steamModsTooLongText
                  : 'Some required mods are not ready to launch directly.';

  final rows = <({String text, bool heading, bool raw})>[];
  void addGroup(String heading, List<Arma3Mod> mods, {required bool showId, String suffix = ''}) {
    if (mods.isEmpty) return;
    rows.add((text: '${tr(heading)} (${mods.length})', heading: true, raw: true));
    const cap = 50;
    for (final m in mods.take(cap)) {
      final idPart = showId && m.id > 0 ? ' (${m.id})' : '';
      final tail = suffix.isEmpty ? '' : ' (${tr(suffix)})';
      rows.add((text: '${m.name}$idPart$tail', heading: false, raw: true));
    }
    if (mods.length > cap) {
      rows.add((text: '... +${mods.length - cap}', heading: false, raw: true));
    }
  }

  addGroup('Missing Creator DLCs', plan.missingDlcs, showId: false);
  addGroup('Missing Workshop mods', plan.missingWorkshop, showId: true);
  addGroup('Downloading', plan.downloadingWorkshop, showId: true);
  addGroup('Outdated / updating', plan.outdatedWorkshop, showId: true);
  addGroup('Unverified Workshop mods', plan.unknownWorkshop, showId: true);
  addGroup('Local / non-Workshop mods', plan.localMods, showId: false, suffix: 'not on Steam Workshop');

  final workshopIds = plan.workshopIdsToOpen;
  final serverLabel = row.title.trim().isEmpty
      ? row.at
      : '${dialogName(row.title).replaceAll(RegExp(r'\s+'), ' ').trim()} (${row.at})';

  var workshopOffset = 0;
  var openingWorkshop = false;
  var disposed = false;
  final openedNotifier = ValueNotifier<String>('');

  return showJoinDialog<Arma3JoinDecision>(
    context,
    name: title,
    width: 560,
    dismiss: const Arma3JoinDecision.cancel(),
    body: (ctx, done) {
      final c = RehlswTheme.of(ctx);
      final m = RehlswTheme.metricsOf(ctx);
      final t = RehlswTheme.textOf(ctx);
      final old = oldLook(ctx);

      Widget notices() => ValueListenableBuilder<String>(
        valueListenable: openedNotifier,
        builder: (ctx, fb, _) {
          final lines = <Widget>[];
          void addNotice(String text, {Key? key, bool raw = false}) {
            if (old != null) {
              lines.add(Padding(
                padding: const EdgeInsets.only(top: 4),
                child: OldLines(text, key: key, look: old, size: 11, color: OldInk.of(ctx, old).dim, raw: raw),
              ));
            } else {
              lines.add(Padding(
                padding: EdgeInsets.only(top: m.px(4)),
                child: PText(text, key: key, style: t.secondary.copyWith(color: c.textMuted), raw: raw),
              ));
            }
          }

          if (plan.modsCut && (hasModItems || plan.transportTooLong)) {
            addNotice('Mod list truncated by server (too long for one query packet).');
          }
          if (plan.transportTooLong && (hasModItems || plan.modsCut)) {
            addNotice('Too many mods for a Steam URL. Open the launcher instead.');
          }
          for (var i = 0; i < plan.advisories.length; i++) {
            addNotice(plan.advisories[i], key: ValueKey<String>('arma-mods:advisory-$i'));
          }
          if (nonStandardQport) {
            addNotice(
              'Non-standard query port (${row.qport}): Launcher will open without auto-connect and copy the address.',
              key: const ValueKey<String>('arma-mods:qport-note'),
            );
          }
          if (fb.isNotEmpty) {
            addNotice(fb, key: const ValueKey<String>('arma-mods:workshop-note'));
          } else if (workshopIds.length > maxWorkshopPagesPerClick && openUrl != null) {
            addNotice(
              'Opens up to $maxWorkshopPagesPerClick of ${workshopIds.length} Workshop pages per click.',
              key: const ValueKey<String>('arma-mods:workshop-note'),
            );
          }
          if (lines.isEmpty) return const SizedBox.shrink();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: lines);
        },
      );

      Widget modList() {
        if (rows.isEmpty) return const SizedBox.shrink();
        if (old != null) {
          final s = OldInk.of(ctx, old);
          final h = math.min(200.0, math.max(60.0, rows.length * 16.0 + 8.0));
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SizedBox(
              height: h,
              child: OldPanel(
                key: const ValueKey<String>('arma-mods:list'),
                look: old,
                contentHeight: (_) => rows.length * 16.0 + 6.0,
                builder: (context, pw) => PxCanvas(
                  sig: (pw, rows.length, old, s, Lang.changes.value),
                  paint: (canvas, size) {
                    for (var i = 0; i < rows.length; i++) {
                      final r = rows[i];
                      final y = 14.0 + i * 16.0;
                      final x = r.heading ? 6.0 : 16.0;
                      final col = r.heading ? s.gold : s.base;
                      oldDraw(canvas, old, PxPaint.fit(old, r.text, math.max(20.0, pw - x - 6), size: 11, raw: true), col, x, y, size: 11, raw: true);
                    }
                  },
                ),
              ),
            ),
          );
        }
        final classic = c.kit != null;
        return Padding(
          padding: EdgeInsets.only(top: m.px(8)),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: m.px(210)),
            child: ListWell(
              key: const ValueKey<String>('arma-mods:list'),
              padding: EdgeInsets.zero,
              decoration: BoxDecoration(
                color: c.list,
                borderRadius: BorderRadius.circular(m.px(4)),
                border: classic ? null : Border.all(color: c.separator),
              ),
              child: ScrollLane(
                builder: (context, ctl) => ListView.builder(
                  controller: ctl,
                  shrinkWrap: true,
                  padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(6)),
                  itemCount: rows.length,
                  itemBuilder: (ctx, i) {
                    final r = rows[i];
                    return Padding(
                      padding: EdgeInsets.only(
                        top: r.heading && i > 0 ? m.px(6) : m.px(1),
                        left: r.heading ? 0 : m.px(10),
                        bottom: m.px(1),
                      ),
                      child: Label(
                        r.text,
                        style: r.heading ? t.bodyBold : t.secondary,
                        color: r.heading ? c.text : c.textSecondary,
                        ellipsis: true,
                        raw: r.raw,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      }

      return _EscFocus(
        onEscape: () => done(const Arma3JoinDecision.cancel()),
        child: _Head(
          title: title,
          sub: sub,
          icon: null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (old != null) ...<Widget>[
                const SizedBox(height: 4),
                OldLines(serverLabel, look: old, size: 11, color: OldInk.of(ctx, old).dim, maxLines: 1, raw: true),
              ] else ...<Widget>[
                SizedBox(height: m.px(4)),
                Label(serverLabel, style: t.secondary, color: c.textMuted, ellipsis: true, raw: true),
              ],
              modList(),
              notices(),
            ],
          ),
        ),
      );
    },
    footerLeft: workshopIds.isEmpty || openUrl == null
        ? null
        : (ctx, done) => _button('Open Workshop pages', () async {
              if (openingWorkshop || disposed) return;
              openingWorkshop = true;
              try {
                final start = workshopOffset >= workshopIds.length ? 0 : workshopOffset;
                final batch = workshopIds.skip(start).take(maxWorkshopPagesPerClick).toList();
                var okCount = 0;
                for (final id in batch) {
                  final ok = await openUrl('steam://url/CommunityFilePage/$id');
                  if (disposed) return;
                  if (ok) okCount++;
                }
                if (okCount == 0) {
                  openedNotifier.value = 'Could not open Steam Workshop pages. Is Steam installed?';
                  return;
                }
                workshopOffset = start + okCount;
                final first = start + 1;
                final last = start + okCount;
                if (okCount < batch.length) {
                  openedNotifier.value = 'Opened $okCount of ${batch.length} Workshop pages in Steam. Some could not be opened.';
                } else if (workshopIds.length > maxWorkshopPagesPerClick) {
                  openedNotifier.value = workshopOffset < workshopIds.length
                      ? 'Opened Workshop pages $first-$last of ${workshopIds.length} in Steam. Click again for more, or press Retry.'
                      : 'Opened Workshop pages $first-$last of ${workshopIds.length} in Steam. Press Retry when ready.';
                } else {
                  openedNotifier.value = okCount == 1
                      ? 'Opened 1 Workshop page in Steam. Press Retry when ready.'
                      : 'Opened $okCount Workshop pages in Steam. Press Retry when ready.';
                }
              } finally {
                openingWorkshop = false;
              }
            }),
    footer: (ctx, done) {
      final joinAnywayAction = plan.joinAnywayTooLong
          ? null
          : () => done(Arma3JoinDecision.direct(plan.joinAnywayModArg));
      return windows
          ? <Widget>[
              _button('Cancel', () => done(const Arma3JoinDecision.cancel())),
              _button('Join anyway', joinAnywayAction),
              _button('Retry', () => done(const Arma3JoinDecision.retry())),
              _button(launcherLabel, () => done(const Arma3JoinDecision.launcher()), primary: true),
            ]
          : <Widget>[
              _button('Cancel', () => done(const Arma3JoinDecision.cancel())),
              _button(launcherLabel, () => done(const Arma3JoinDecision.launcher())),
              _button('Join anyway', joinAnywayAction),
              _button('Retry', () => done(const Arma3JoinDecision.retry()), primary: true),
            ];
    },
  ).whenComplete(() {
    disposed = true;
    openedNotifier.dispose();
  });
}

/// Icon, title and question of a dialog, then its own content.
/// The frame around a dialog shows [title] in its caption (a program wide look, 13 S100h).
class _Caption extends InheritedWidget {
  const _Caption({required this.title, required super.child});

  final String title;

  static String? of(BuildContext context) => context.getInheritedWidgetOfExactType<_Caption>()?.title;

  @override
  bool updateShouldNotify(_Caption old) => old.title != title;
}

class _Head extends StatelessWidget {
  const _Head({super.key, required this.title, required this.sub, required this.icon, this.child, this.expand = false});

  final String title;
  final String sub;
  final String? icon;
  final Widget? child;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final old = oldLook(context);
    if (old != null) {
      // the old dialog: the title stands in the title bar, the first paragraph in the text colour, the rest dim
      final s = OldInk.of(context, old);
      final i = sub.indexOf('\n');
      return Column(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          OldLines(i < 0 ? sub : sub.substring(0, i), look: old, color: child == null ? s.base : s.dim),
          if (i >= 0) OldLines(sub.substring(i + 1), look: old, color: s.dim),
          if (child != null) (expand ? Expanded(child: child!) : child!),
        ],
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(m.px(18), m.px(16), m.px(18), m.px(14)),
      child: Row(
        crossAxisAlignment: expand ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: EdgeInsets.only(top: m.px(2)),
                child: GameIcon(icon!, size: 32),
              ),
            ),
            SizedBox(width: m.px(18)),
          ],
          Expanded(
            child: Column(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_Caption.of(context) != title) ...<Widget>[
                  Label(
                    title,
                    style: t.title.copyWith(fontSize: t.title.fontSize! + 1),
                    color: c.text,
                  ),
                  SizedBox(height: m.px(3)),
                ],
                PText(sub, style: t.body.copyWith(color: c.textSecondary)),
                if (child != null) (expand ? Expanded(child: child!) : child!),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Server name text without colour codes for dialogs.
String dialogName(String raw) => tidyRuns(nameRuns(raw)).map((r) => r.$1).join();

enum _ChooseSortColumn { game, version, file }

class _ChooseClassicSortArrow extends CustomPainter {
  const _ChooseClassicSortArrow({required this.ascending, required this.color});

  final bool ascending;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Path();
    if (ascending) {
      p
        ..moveTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
    } else {
      p
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close();
    }
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ChooseClassicSortArrow old) => old.ascending != ascending || old.color != color;
}
