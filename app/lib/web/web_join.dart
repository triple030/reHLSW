import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../core/clipboard.dart';
import '../core/rows.dart';
import '../core/servers_model.dart';
import '../theme/theme.dart';
import '../ui/classic/old_parts.dart' show OldButton, oldLook;
import '../ui/servers/join_dialogs.dart' show AppJoinUi, showJoinDialog;
import '../ui/widgets/controls.dart' show ButtonKind, Label, SkinButton;
import '../ui/widgets/desktop_app.dart' show DesktopAppBlue, DesktopAppButton, desktopAppDownloadUrl;
import '../ui/widgets/paint.dart' show GameIcon;
import 'web_links.dart';

/// What a start asks first; nothing starts here, so it is never called.
class WebJoinFlow {
  Future<bool> Function(JoinEntry entry)? beforeStart;
}

/// Joins of the web version: a link the browser hands to Steam, to the desktop app or to the join page of the game. No
/// programs, no saved passwords, no waiting for a slot. The members are those of the desktop's controller the windows use.
class JoinController {
  JoinController({
    required this.model,
    required this.ui,
    required this.launcher,
    required ProtectedStore store,
    Object? system,
    Object? library,
    List<JoinEntry> entries = const <JoinEntry>[],
  });

  final ServersModel model;
  final JoinUi ui;

  /// Opens the links.
  final ProcessLauncher launcher;
  final WebJoinFlow flow = WebJoinFlow();

  Future<void> Function(GameDef game, {String client})? installClient;
  Future<bool> Function(JoinEntry entry, Cod2InstallInfo info)? installCod2x;
  Future<bool> Function(JoinEntry entry, Cod4InstallInfo info)? installCod4x;
  String Function(String host, int port)? carrierOf;
  void Function(ListRow row, LiveResult live)? onRetryDetail;
  void Function(ListRow row)? onAutoRetryStart;
  void Function()? onRetryChanged;
  void Function()? onGameLaunched;
  Future<Arma3JoinDecision> Function(
    JoinRow row,
    Arma3ModPlan plan, {
    required bool nonStandardQport,
    required bool windows,
  })? armaModDialog;

  bool get autoRetry => false;
  set autoRetry(bool v) {}
  ListRow? get retrying => null;
  void stopRetry() {}

  bool quiet(ListRow r) => false;
  bool hasPassword(ListRow r) => false;
  void forgetPassword(ListRow r) {}

  List<JoinEntry> get choices => const <JoinEntry>[];
  List<(JoinEntry, String)> compatibleClients(ListRow r) => const <(JoinEntry, String)>[];
  Future<JoinEntry?> chooseExe(String game) async => null;
  bool removeEntry(JoinEntry entry) => false;
  void followLaunch(String title, String exe, {required bool bySteam}) {}
  Future<JoinOutcome> connectWithEntry(ListRow r, JoinEntry entry) => connect(r);
  Future<JoinOutcome> otherClient(ListRow r) => connect(r);

  static JoinRow rowOf(ListRow r) => JoinRow(
    host: r.rec.host,
    port: r.rec.port,
    qport: r.rec.queryPort,
    game: r.rec.game,
    title: plainText(r.rec.name),
    locked: r.rec.password,
    invite: r.rec.invite,
    joinCode: r.rec.joinCode,
  );

  Future<JoinOutcome> connect(ListRow r) async {
    final link = webJoinOf(model.catalog, r.rec);
    if (link == null) {
      return _say(const JoinOutcome('refused'), 'This address cannot be joined.');
    }
    if (link.kind == WebJoinKind.desktop && ui is AppJoinUi) {
      return _connectDesktopDialog(r, link, ui as AppJoinUi);
    }
    return _openLink(r, link, copyAddress: link.kind == WebJoinKind.desktop);
  }

  Future<JoinOutcome> _connectDesktopDialog(ListRow r, ({WebJoinKind kind, String url}) link, AppJoinUi appUi) async {
    final rec = r.rec;
    final game = rec.game.isNotEmpty ? rec.game : model.game;
    final icon = appUi.iconOf(game);
    final title = plainText(rec.name).replaceAll(RegExp(r'\s+'), ' ').trim();
    Future<bool>? copying;
    Future<String?>? opening;

    final action = await showJoinDialog<String>(
      appUi.context(),
      name: 'Connect',
      width: 440,
      dismiss: '',
      body: (ctx, done) {
        final c = RehlswTheme.of(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        final old = oldLook(ctx) != null;
        final ink = c.kit != null ? c.text : c.textSecondary;
        final head = game.isEmpty ? 'Only in the desktop app.' : 'Starting $game requires the reHLSW desktop app.';
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(key: const ValueKey<String>('desktop-join:mark'), width: m.px(32), height: 3, color: DesktopAppBlue.mark),
            SizedBox(height: m.px(12)),
            if (GameIcon.exists(icon)) ...<Widget>[GameIcon(icon), SizedBox(height: m.px(8))],
            PText(
              head,
              key: const ValueKey<String>('desktop-join:headline'),
              textAlign: TextAlign.center,
              style: t.body.copyWith(color: c.text, fontSize: m.px(16), height: 1.25, fontWeight: FontWeight.w700),
            ),
            SizedBox(height: m.px(10)),
            if (title.isNotEmpty)
              Label(title, style: t.bodyBold, color: c.text, raw: true, ellipsis: true),
            Label(r.address, key: const ValueKey<String>('desktop-join:address'), style: t.secondary, color: ink, raw: true),
            SizedBox(height: m.px(14)),
            DesktopAppButton(
              'Download reHLSW on GitHub',
              key: const ValueKey<String>('desktop-join:download'),
              height: m.px(28),
              padding: m.px(14),
              url: desktopAppDownloadUrl,
            ),
          ],
        );
        return old ? content : Padding(padding: EdgeInsets.fromLTRB(m.px(20), m.px(18), m.px(20), m.px(14)), child: content);
      },
      footer: (ctx, done) {
        Widget btn(String label, String keyName, VoidCallback onTap, {bool primary = false}) {
          final old = oldLook(ctx);
          return old != null
              ? OldButton(label, key: ValueKey<String>(keyName), look: old, isDefault: primary, onTap: onTap)
              : SkinButton(
                  key: ValueKey<String>(keyName),
                  label: label,
                  kind: primary ? ButtonKind.primary : ButtonKind.subtle,
                  minWidth: primary ? 76 : 66,
                  onTap: onTap,
                );
        }

        // Trigger browser clipboard and custom URL actions synchronously within the user tap gesture.
        return <Widget>[
          btn('Open reHLSW', 'desktop-join:open', () {
            copying = copyText(r.address);
            opening = launcher.open(link.url);
            done('open');
          }),
          btn('Copy IP address', 'desktop-join:copy', () {
            copying = copyText(r.address);
            done('copy');
          }),
          btn('Close', 'desktop-join:close', () => done(''), primary: true),
        ];
      },
    );

    if (action == 'open') {
      return _finishOpen(r, link, opening ?? launcher.open(link.url), copying ?? copyText(r.address));
    }
    if (action == 'copy') {
      final ok = await (copying ?? copyText(r.address));
      return _say(const JoinOutcome('cancelled'), ok ? 'Copied ${r.address}' : 'Could not copy ${r.address}');
    }
    return const JoinOutcome('cancelled');
  }

  Future<JoinOutcome> _openLink(ListRow r, ({WebJoinKind kind, String url}) link, {required bool copyAddress}) {
    // the clipboard and the link need the click that is still being handled: no wait before them
    final copying = copyAddress ? copyText(r.address) : Future<bool>.value(false);
    final opening = launcher.open(link.url);
    return _finishOpen(r, link, opening, copying);
  }

  Future<JoinOutcome> _finishOpen(ListRow r, ({WebJoinKind kind, String url}) link, Future<String?> opening, Future<bool> copying) async {
    final err = await opening;
    if (err != null) {
      return _say(JoinOutcome('failed', err), err);
    }
    final rec = r.rec;
    if (link.kind != WebJoinKind.page) {
      model.history.record(rec.game, rec.host, rec.port, rec.queryPort, plainText(rec.name));
      model.saveHistory();
    } else if (validWardogsJoinUrl(rec.invite)) {
      model.history.record(
        rec.game.isEmpty ? 'WARDOGS' : rec.game,
        '',
        0,
        0,
        plainText(rec.name),
        invite: rec.invite,
        joinCode: rec.joinCode,
      );
      model.saveHistory();
    }
    model
      ..used(rec.game)
      ..settingsChanged();
    final game = rec.game.isEmpty ? 'the game' : rec.game;
    final ok = await copying;
    final note = ok
        ? 'Address copied. Opens in the reHLSW desktop app if installed.'
        : link.kind == WebJoinKind.desktop
            ? 'Requested ${r.address} in reHLSW. Copy the address manually if it did not open.'
            : 'Opened $game for ${r.address}';
    return _say(JoinOutcome('url', link.url), note);
  }

  JoinOutcome _say(JoinOutcome out, String text) {
    model
      ..note = text
      ..touched();
    return out;
  }

  void dispose() {}
}
