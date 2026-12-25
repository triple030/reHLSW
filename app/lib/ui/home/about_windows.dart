import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/widgets.dart';

import '../../core/credits.dart';
import '../../core/desktop.dart';
import '../../core/version.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart' show oldLook;
import '../games/dialog_frame.dart';
import '../widgets/controls.dart' show ButtonKind, SkinButton;
import '../widgets/scroll_lane.dart';

/// Opens an https address (links of Credits); tests replace it.
void Function(String url) openAboutLink = (u) => DesktopPlatform.current.openHttpsUrl(u);

/// Credits (13 S98k): 500 x 480, flat logo header at top,
/// scrollable text with underlined links opened by a click, bright headings, and Close.
Future<void> showCredits(BuildContext context, {String version = appVersion}) => showWindowDialog<void>(
  context,
  name: 'credits',
  width: 500,
  height: 480,
  title: 'Credits',
  belowTitleBar: true,
  body: (ctx, close) {
    final c = RehlswTheme.of(ctx);
    final m = RehlswTheme.metricsOf(ctx);
    final t = RehlswTheme.textOf(ctx);
    final old = oldLook(ctx);
    return Padding(
      padding: EdgeInsets.fromLTRB(m.px(20), m.px(14), m.px(20), m.px(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _CreditsHeader(version: version),
          SizedBox(height: m.px(14)),
          Expanded(child: CreditsText(lines: creditsLines(version))),
          SizedBox(height: m.px(12)),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: PText(
                  'Independent project, not affiliated with Valve or any game publisher. All trademarks belong to their respective owners.',
                  key: const ValueKey<String>('credits:disclaimer'),
                  style: t.secondary.copyWith(color: c.textMuted),
                ),
              ),
              SizedBox(width: m.px(12)),
              SkinButton(
                key: const ValueKey<String>('dialog-button:Close'),
                label: 'Close',
                kind: ButtonKind.primary,
                minWidth: 80,
                heightPx: old != null ? m.px(24) : null,
                onTap: close,
              ),
            ],
          ),
        ],
      ),
    );
  },
);

/// Centered flat brand lockup: official flat mark beside crisp vector wordmark and version.
class _CreditsHeader extends StatelessWidget {
  const _CreditsHeader({required this.version});
  final String version;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final iconSize = m.px(44);
    final titleSize = (22 + m.textSize).clamp(18.0, 28.0).roundToDouble();
    final verSize = (11 + m.textSize).clamp(10.0, 14.0).roundToDouble();
    return Center(
      child: PixelSnap(
        loose: false,
        child: Row(
          key: const ValueKey<String>('credits:logo'),
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Image.asset(
              'pixel/credits-logo.png',
              width: iconSize,
              height: iconSize,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
            ),
            SizedBox(width: m.px(12)),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'reHLSW',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Segoe UI',
                      fontFamilyFallback: const <String>['Tahoma', 'DejaVu Sans', 'Arial', 'sans-serif'],
                      fontSize: titleSize,
                      fontWeight: FontWeight.w700,
                      height: (titleSize + 2) / titleSize,
                      letterSpacing: -0.3,
                      color: c.text,
                    ),
                  ),
                  SizedBox(height: m.px(2)),
                  Text(
                    'v$version',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Segoe UI',
                      fontFamilyFallback: const <String>['Tahoma', 'DejaVu Sans', 'Arial', 'sans-serif'],
                      fontSize: verSize,
                      fontWeight: FontWeight.w400,
                      height: (verSize + 3) / verSize,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The credits lines in a sunken field with a scroll lane.
class CreditsText extends StatefulWidget {
  const CreditsText({super.key, required this.lines});
  final List<CreditsLine> lines;

  @override
  State<CreditsText> createState() => _CreditsTextState();
}

class _CreditsTextState extends State<CreditsText> {
  final Map<(int, int), TapGestureRecognizer> _recognizers = <(int, int), TapGestureRecognizer>{};

  void _disposeRecognizers() {
    for (final r in _recognizers.values) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void didUpdateWidget(covariant CreditsText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.lines, widget.lines)) {
      _disposeRecognizers();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  TapGestureRecognizer _recognizerFor(int lineIndex, int pieceIndex, String url) =>
      _recognizers.putIfAbsent((lineIndex, pieceIndex), () => TapGestureRecognizer()..onTap = () => openAboutLink(url));

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final headColor = c.kit?.classic == '2003' ? (c.role('accent/gold') ?? c.text) : c.text;
    final linkColor = c.link;
    return Container(
      key: const ValueKey<String>('credits:text'),
      decoration: BoxDecoration(color: c.list, borderRadius: BorderRadius.circular(m.radiusCard)),
      clipBehavior: Clip.antiAlias,
      child: ScrollLane(
        builder: (context, ctl) => ListView.builder(
          controller: ctl,
          padding: EdgeInsets.fromLTRB(m.px(10), m.px(8), m.px(10), m.px(8)),
          itemCount: widget.lines.length,
          itemBuilder: (context, i) {
            final l = widget.lines[i];
            if (l.kind == 2) {
              return SizedBox(height: m.px(12));
            }
            final isHeading = l.kind == 1;
            final base = isHeading
                ? t.bodyBold.copyWith(color: headColor, height: 1.35)
                : t.body.copyWith(color: c.textSecondary, height: 1.4);
            return Padding(
              padding: isHeading
                  ? EdgeInsets.only(top: m.px(2), bottom: m.px(3))
                  : EdgeInsets.symmetric(vertical: m.px(1.5)),
              child: PText.rich(
                TextSpan(
                  style: base,
                  children: <InlineSpan>[
                    for (var j = 0; j < l.pieces.length; j++)
                      l.pieces[j].url.isEmpty
                          ? TextSpan(text: l.pieces[j].text)
                          : TextSpan(
                              text: l.pieces[j].text,
                              style: base.copyWith(
                                color: linkColor,
                                decoration: TextDecoration.underline,
                                decorationColor: linkColor.withValues(alpha: 0.75),
                              ),
                              recognizer: _recognizerFor(i, j, l.pieces[j].url),
                              mouseCursor: SystemMouseCursors.click,
                            ),
                  ],
                ),
                key: ValueKey<String>('credits-line:$i'),
              ),
            );
          },
        ),
      ),
    );
  }
}

