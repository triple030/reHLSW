import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/lang.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import 'join_dialogs.dart';
import 'lists_parts.dart';
import 'rcon_players_tab.dart' show rconTargetStillValid;

/// Formats one or more [RconCommandPlan] previews for confirmation dialogs (`<first> (+N more)`).
String? formatRconCommandPreview(List<RconCommandPlan> plans) {
  final previews = <String>[
    for (final p in plans)
      if (p.displayPreview.isNotEmpty) p.displayPreview,
  ];
  if (previews.isEmpty) {
    return null;
  }
  if (previews.length == 1) {
    return previews.first;
  }
  return '${previews.first} (+${previews.length - 1} more)';
}

Widget _dialogBtn(String label, VoidCallback? onTap, {bool primary = false}) => Builder(
  key: ValueKey<String>('join-button:$label'),
  builder: (context) => oldLook(context) != null
      ? OldButton(label, look: oldLook(context)!, isDefault: primary, onTap: onTap)
      : SkinButton(label: label, kind: primary ? ButtonKind.primary : ButtonKind.subtle, minWidth: primary ? 82 : 66, onTap: onTap),
);

Widget _commandPreviewRow(BuildContext context, String preview) {
  final old = oldLook(context);
  if (old != null) {
    final s = OldInk.of(context, old);
    return OldLines(
      '${tr('Command:')} $preview',
      key: const ValueKey<String>('rcon-confirm:command-preview'),
      look: old,
      size: 11,
      color: s.dim,
      raw: true,
    );
  }
  final c = RehlswTheme.of(context);
  final t = RehlswTheme.textOf(context);
  return Text(
    '${tr('Command:')} $preview',
    key: const ValueKey<String>('rcon-confirm:command-preview'),
    style: t.mono.copyWith(color: c.textMuted),
    softWrap: true,
  );
}

/// Shared confirmation dialog for RCON admin actions across modern and classic 2003 skins,
/// optionally showing a restrained monochrome monospace `Command:` preview below the message.
Future<bool> confirmRconAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String? commandPreview,
}) async {
  final preview = (commandPreview ?? '').trim();
  final ok = await showJoinDialog<bool>(
    context,
    name: title,
    width: 420,
    dismiss: false,
    body: (ctx, _) {
      final old = oldLook(ctx);
      if (old != null) {
        final s = OldInk.of(ctx, old);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            OldLines(message, look: old, color: s.base),
            if (preview.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              _commandPreviewRow(ctx, preview),
            ],
          ],
        );
      }
      final c = RehlswTheme.of(ctx);
      final m = RehlswTheme.metricsOf(ctx);
      final t = RehlswTheme.textOf(ctx);
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(18), m.px(16), m.px(18), m.px(14)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Label(title, style: t.bodyBold, color: c.text),
            SizedBox(height: m.px(6)),
            PText(message, style: t.body.copyWith(color: c.textSecondary)),
            if (preview.isNotEmpty) ...<Widget>[
              SizedBox(height: m.px(8)),
              _commandPreviewRow(ctx, preview),
            ],
          ],
        ),
      );
    },
    footer: (ctx, done) => <Widget>[
      _dialogBtn('Cancel', () => done(false)),
      _dialogBtn(confirmLabel, () => done(true), primary: true),
    ],
  );
  return ok && context.mounted;
}

/// Returns true iff the connected server supports at least one capability-gated Quick Action.
bool hasRconQuickActions(RconController controller) {
  if (!controller.connected) {
    return false;
  }
  if (controller.canSetServerPassword || controller.canSay) {
    return true;
  }
  for (final action in RconQuickAction.values) {
    if (controller.planQuickAction(action) != null) {
      return true;
    }
  }
  return false;
}

/// Builds the capability-gated `Actions` menu shared by modern [RconWorkspace] and classic [_OldRconBand].
List<MenuEntry> buildRconQuickActionsMenu(BuildContext context, RconController controller) {
  if (!controller.connected) {
    return const <MenuEntry>[];
  }
  final on = controller.connected && !controller.busy;
  final rowKey = controller.row?.key;
  final server = Q3Text.plain(controller.row?.row.name ?? '').trim();
  final serverLabel = server.isNotEmpty ? server : (controller.row?.address ?? '');

  Future<void> runConfirmed(RconQuickAction action, String title, String message, String confirmLabel) async {
    final plan = controller.planQuickAction(action);
    if (plan == null) {
      return;
    }
    if (await confirmRconAction(
          context,
          title: title,
          message: message,
          confirmLabel: confirmLabel,
          commandPreview: plan.displayPreview,
        ) &&
        rconTargetStillValid(controller, rowKey)) {
      await controller.runQuickAction(action, confirmedPlan: plan);
    }
  }

  final topEntries = <MenuEntry>[
    if (controller.canSetServerPassword)
      MenuEntry(
        'Server Password...',
        key: const ValueKey<String>('rcon-action:server-password'),
        enabled: on,
        onTap: () => unawaited(showRconServerPasswordDialog(context, controller)),
      ),
    if (controller.canSay)
      MenuEntry(
        'Announce to Server...',
        key: const ValueKey<String>('rcon-action:announce'),
        enabled: on,
        onTap: () => unawaited(showRconAnnounceDialog(context, controller)),
      ),
  ];

  final restartRoundPlan = controller.planQuickAction(RconQuickAction.restartRound);
  final restartMapPlan = controller.planQuickAction(RconQuickAction.restartMap);
  final endWarmupPlan = controller.planQuickAction(RconQuickAction.endWarmup);
  final ffOnPlan = controller.planQuickAction(RconQuickAction.friendlyFireOn);
  final ffOffPlan = controller.planQuickAction(RconQuickAction.friendlyFireOff);
  final kickBotsPlan = controller.planQuickAction(RconQuickAction.kickAllBots);
  final saveWorldPlan = controller.planQuickAction(RconQuickAction.saveWorld);
  final ffState = controller.friendlyFireEnabled;

  final gameEntries = <MenuEntry>[
    if (restartRoundPlan != null)
      MenuEntry(
        'Restart Round',
        key: const ValueKey<String>('rcon-action:restart-round'),
        enabled: on,
        onTap: () => unawaited(
          runConfirmed(
            RconQuickAction.restartRound,
            'Restart Round',
            'Restart the current round on $serverLabel?',
            'Restart Round',
          ),
        ),
      ),
    if (restartMapPlan != null)
      MenuEntry(
        'Restart Map',
        key: const ValueKey<String>('rcon-action:restart-map'),
        enabled: on,
        onTap: () => unawaited(
          runConfirmed(
            RconQuickAction.restartMap,
            'Restart Map',
            'Restart the current map on $serverLabel?',
            'Restart Map',
          ),
        ),
      ),
    if (endWarmupPlan != null)
      MenuEntry(
        'End Warmup',
        key: const ValueKey<String>('rcon-action:end-warmup'),
        enabled: on,
        onTap: () => unawaited(
          runConfirmed(
            RconQuickAction.endWarmup,
            'End Warmup',
            'End the warmup on $serverLabel?',
            'End Warmup',
          ),
        ),
      ),
    if (ffOnPlan != null && ffOffPlan != null)
      MenuEntry(
        'Friendly Fire',
        key: const ValueKey<String>('rcon-action:friendly-fire'),
        enabled: on,
        submenu: <MenuEntry>[
          MenuEntry(
            'On',
            key: const ValueKey<String>('rcon-action:ff-on'),
            enabled: on,
            checked: ffState == true,
            onTap: () => unawaited(
              runConfirmed(
                RconQuickAction.friendlyFireOn,
                'Friendly Fire',
                'Turn friendly fire on for $serverLabel?',
                'On',
              ),
            ),
          ),
          MenuEntry(
            'Off',
            key: const ValueKey<String>('rcon-action:ff-off'),
            enabled: on,
            checked: ffState == false,
            onTap: () => unawaited(
              runConfirmed(
                RconQuickAction.friendlyFireOff,
                'Friendly Fire',
                'Turn friendly fire off for $serverLabel?',
                'Off',
              ),
            ),
          ),
        ],
      ),
    if (kickBotsPlan != null)
      MenuEntry(
        'Kick All Bots',
        key: const ValueKey<String>('rcon-action:kick-bots'),
        enabled: on,
        onTap: () => unawaited(
          runConfirmed(
            RconQuickAction.kickAllBots,
            'Kick All Bots',
            'Kick all bots from $serverLabel?',
            'Kick All Bots',
          ),
        ),
      ),
    if (saveWorldPlan != null)
      MenuEntry(
        'Save World',
        key: const ValueKey<String>('rcon-action:save-world'),
        enabled: on,
        onTap: () => unawaited(controller.runQuickAction(RconQuickAction.saveWorld)),
      ),
  ];

  return <MenuEntry>[
    ...topEntries,
    if (topEntries.isNotEmpty && gameEntries.isNotEmpty) const MenuEntry.separator(),
    ...gameEntries,
  ];
}

/// Secure Server Password dialog wired to `connectpassword:set` and `connectpassword:clear`.
/// Never reveals or logs plaintext passwords; always shows a masked `Command:` preview.
Future<void> showRconServerPasswordDialog(BuildContext context, RconController controller) async {
  final set = controller.activeSet;
  if (!controller.connected || set == null || !controller.canSetServerPassword) {
    return;
  }
  final rowKey = controller.row?.key;
  final locked = controller.row?.rec.password ?? false;
  final maskedPreview = planRconServerPassword(set, '****', protocolOverride: controller.protocol)?.displayPreview ?? '';
  final ctl = TextEditingController();
  var touched = false;

  try {
    await showJoinDialog<void>(
      context,
      name: 'Server password',
      width: 420,
      dismiss: null,
      dismissOnScrim: false,
      body: (ctx, done) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final err = rconServerPasswordError(ctl.text, protocol: controller.protocol, utf8: set.utf8);
          final shownErr = touched ? err : null;
          final old = oldLook(ctx);
          final statusLine = locked ? 'Server currently has a password.' : 'Server has no password.';

          void submitSet() {
            touched = true;
            if (rconServerPasswordError(ctl.text, protocol: controller.protocol, utf8: set.utf8) != null) {
              setLocal(() {});
              return;
            }
            final pw = ctl.text;
            done(null);
            if (rconTargetStillValid(controller, rowKey)) {
              unawaited(controller.setServerPassword(pw));
            }
          }

          if (old != null) {
            final s = OldInk.of(ctx, old);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                OldLines(statusLine, look: old, size: 11, color: s.dim),
                const SizedBox(height: 8),
                OldLines('New server password:', look: old, color: s.base),
                const SizedBox(height: 4),
                SkinField(
                  key: const ValueKey<String>('rcon-pw:input'),
                  controller: ctl,
                  obscure: true,
                  autofocus: true,
                  maxLength: 256,
                  heightPx: 22,
                  onChanged: (_) => setLocal(() => touched = true),
                  onSubmitted: (_) => submitSet(),
                ),
                if (maskedPreview.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  _commandPreviewRow(ctx, maskedPreview),
                ],
                if (shownErr != null) ...<Widget>[
                  const SizedBox(height: 6),
                  OldLines(shownErr, key: const ValueKey<String>('rcon-pw:error'), look: old, size: 11, color: OldInk.error),
                ],
              ],
            );
          }

          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          return Padding(
            padding: EdgeInsets.fromLTRB(m.px(18), m.px(16), m.px(18), m.px(14)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Label('Server password', style: t.bodyBold, color: c.text),
                SizedBox(height: m.px(4)),
                Label(statusLine, style: t.secondary, color: c.textMuted),
                SizedBox(height: m.px(10)),
                Label('New server password:', style: t.secondary, color: c.textSecondary),
                SizedBox(height: m.px(4)),
                SkinField(
                  key: const ValueKey<String>('rcon-pw:input'),
                  controller: ctl,
                  obscure: true,
                  autofocus: true,
                  maxLength: 256,
                  onChanged: (_) => setLocal(() => touched = true),
                  onSubmitted: (_) => submitSet(),
                ),
                if (maskedPreview.isNotEmpty) ...<Widget>[
                  SizedBox(height: m.px(8)),
                  _commandPreviewRow(ctx, maskedPreview),
                ],
                if (shownErr != null) ...<Widget>[
                  SizedBox(height: m.px(6)),
                  Label(shownErr, key: const ValueKey<String>('rcon-pw:error'), style: t.secondary, color: c.pingBad),
                ],
              ],
            ),
          );
        },
      ),
      footerLeft: controller.canClearServerPassword
          ? (ctx, done) => _dialogBtn('Clear Password', () {
              done(null);
              if (rconTargetStillValid(controller, rowKey)) {
                unawaited(controller.clearServerPassword());
              }
            })
          : null,
      footer: (ctx, done) => <Widget>[
        _dialogBtn('Cancel', () => done(null)),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: ctl,
          builder: (ctx, val, _) {
            final valid = rconServerPasswordError(val.text, protocol: controller.protocol, utf8: set.utf8) == null;
            return _dialogBtn(
              'Set Password',
              valid
                  ? () {
                      final pw = ctl.text;
                      done(null);
                      if (rconTargetStillValid(controller, rowKey)) {
                        unawaited(controller.setServerPassword(pw));
                      }
                    }
                  : null,
              primary: true,
            );
          },
        ),
      ],
    );
  } finally {
    ctl.dispose();
  }
}

/// 1-line announcement dialog with live `Command:` preview wired to `RconController.say`.
Future<void> showRconAnnounceDialog(BuildContext context, RconController controller) async {
  if (!controller.connected || !controller.canSay) {
    return;
  }
  final rowKey = controller.row?.key;
  final ctl = TextEditingController();
  try {
    await showJoinDialog<void>(
      context,
      name: 'Announce to Server...',
      width: 420,
      dismiss: null,
      body: (ctx, done) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final preview = controller.planSay(ctl.text)?.displayPreview ??
              (controller.activeSet?.cmd('say') ?? '');
          final old = oldLook(ctx);

          void submit() {
            final text = ctl.text.trim();
            if (text.isEmpty) {
              return;
            }
            done(null);
            if (rconTargetStillValid(controller, rowKey)) {
              unawaited(controller.say(text));
            }
          }

          if (old != null) {
            final s = OldInk.of(ctx, old);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                OldLines('Announcement:', look: old, color: s.base),
                const SizedBox(height: 4),
                SkinField(
                  key: const ValueKey<String>('rcon-announce:input'),
                  controller: ctl,
                  autofocus: true,
                  maxLength: 240,
                  heightPx: 22,
                  onChanged: (_) => setLocal(() {}),
                  onSubmitted: (_) => submit(),
                ),
                if (preview.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  _commandPreviewRow(ctx, preview),
                ],
              ],
            );
          }

          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          return Padding(
            padding: EdgeInsets.fromLTRB(m.px(18), m.px(16), m.px(18), m.px(14)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Label('Announcement:', style: t.secondary, color: c.textSecondary),
                SizedBox(height: m.px(4)),
                SkinField(
                  key: const ValueKey<String>('rcon-announce:input'),
                  controller: ctl,
                  autofocus: true,
                  maxLength: 240,
                  onChanged: (_) => setLocal(() {}),
                  onSubmitted: (_) => submit(),
                ),
                if (preview.isNotEmpty) ...<Widget>[
                  SizedBox(height: m.px(8)),
                  _commandPreviewRow(ctx, preview),
                ],
              ],
            ),
          );
        },
      ),
      footer: (ctx, done) => <Widget>[
        _dialogBtn('Cancel', () => done(null)),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: ctl,
          builder: (ctx, val, _) => _dialogBtn(
            'Send',
            val.text.trim().isEmpty
                ? null
                : () {
                    final text = ctl.text.trim();
                    done(null);
                    if (rconTargetStillValid(controller, rowKey)) {
                      unawaited(controller.say(text));
                    }
                  },
            primary: true,
          ),
        ),
      ],
    );
  } finally {
    ctl.dispose();
  }
}

/// Manual Unban ID dialog for listless RCON games (such as ARK and Project Zomboid).
Future<void> showRconManualUnbanDialog(BuildContext context, RconController controller) async {
  final set = controller.activeSet;
  if (!controller.connected || set == null || !controller.canManualUnban) {
    return;
  }
  final rowKey = controller.row?.key;
  final ctl = TextEditingController();
  var touched = false;
  final isName = set.isNameBanTarget;
  final label = isName ? 'Player name or login:' : 'SteamID or GUID:';
  final errText = isName ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.';

  try {
    await showJoinDialog<void>(
      context,
      name: 'Unban ID...',
      width: 420,
      dismiss: null,
      body: (ctx, done) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final target = ctl.text.trim();
          final valid = isValidBanIdTarget(target, set);
          final preview = valid ? (controller.planManualUnban(target, byIp: false)?.displayPreview ?? '') : '';
          final shownErr = touched && !valid ? errText : null;
          final old = oldLook(ctx);

          void submit() {
            touched = true;
            if (!isValidBanIdTarget(ctl.text.trim(), set)) {
              setLocal(() {});
              return;
            }
            final t = ctl.text.trim();
            done(null);
            if (rconTargetStillValid(controller, rowKey)) {
              unawaited(controller.unbanManual(t, byIp: false));
            }
          }

          if (old != null) {
            final s = OldInk.of(ctx, old);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                OldLines(label, look: old, color: s.base),
                const SizedBox(height: 4),
                SkinField(
                  key: const ValueKey<String>('rcon-unban-manual:input'),
                  controller: ctl,
                  autofocus: true,
                  maxLength: 64,
                  heightPx: 22,
                  onChanged: (_) => setLocal(() => touched = true),
                  onSubmitted: (_) => submit(),
                ),
                if (preview.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  _commandPreviewRow(ctx, preview),
                ],
                if (shownErr != null) ...<Widget>[
                  const SizedBox(height: 6),
                  OldLines(shownErr, key: const ValueKey<String>('rcon-unban-manual:error'), look: old, size: 11, color: OldInk.error),
                ],
              ],
            );
          }

          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          return Padding(
            padding: EdgeInsets.fromLTRB(m.px(18), m.px(16), m.px(18), m.px(14)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Label(label, style: t.secondary, color: c.textSecondary),
                SizedBox(height: m.px(4)),
                SkinField(
                  key: const ValueKey<String>('rcon-unban-manual:input'),
                  controller: ctl,
                  autofocus: true,
                  maxLength: 64,
                  onChanged: (_) => setLocal(() => touched = true),
                  onSubmitted: (_) => submit(),
                ),
                if (preview.isNotEmpty) ...<Widget>[
                  SizedBox(height: m.px(8)),
                  _commandPreviewRow(ctx, preview),
                ],
                if (shownErr != null) ...<Widget>[
                  SizedBox(height: m.px(6)),
                  Label(shownErr, key: const ValueKey<String>('rcon-unban-manual:error'), style: t.secondary, color: c.pingBad),
                ],
              ],
            ),
          );
        },
      ),
      footer: (ctx, done) => <Widget>[
        _dialogBtn('Cancel', () => done(null)),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: ctl,
          builder: (ctx, val, _) {
            final valid = isValidBanIdTarget(val.text.trim(), set);
            return _dialogBtn(
              'Unban',
              valid
                  ? () {
                      final t = ctl.text.trim();
                      done(null);
                      if (rconTargetStillValid(controller, rowKey)) {
                        unawaited(controller.unbanManual(t, byIp: false));
                      }
                    }
                  : null,
              primary: true,
            );
          },
        ),
      ],
    );
  } finally {
    ctl.dispose();
  }
}

/// Kick-with-reason dialog that shows the live reason-specific `Command:` preview from [RconCommandPlan].
void showRconKickReasonDialog(
  BuildContext context, {
  required RconController controller,
  required List<RconPlayer> selected,
  required String label,
  required void Function(String reason) onSubmit,
}) {
  final ctl = TextEditingController();
  void submit(VoidCallback close) {
    final r = ctl.text.trim();
    close();
    onSubmit(r);
  }

  showSkinDialog(
    context,
    title: 'Kick player',
    width: 420,
    submit: submit,
    onClosed: ctl.dispose,
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final c = RehlswTheme.of(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        final plans = <RconCommandPlan>[
          for (final p in selected)
            if (controller.planKick(p, reason: ctl.text.trim()) != null)
              controller.planKick(p, reason: ctl.text.trim())!,
        ];
        final preview = formatRconCommandPreview(plans) ?? '';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Label(label, style: t.secondary, color: c.textSecondary),
            SizedBox(height: m.px(4)),
            SkinField(
              key: const ValueKey<String>('rcon-kick-reason:input'),
              controller: ctl,
              autofocus: true,
              maxLength: 160,
              onChanged: (_) => setLocal(() {}),
              onSubmitted: (_) => submit(close),
            ),
            if (preview.isNotEmpty) ...<Widget>[
              SizedBox(height: m.px(8)),
              _commandPreviewRow(ctx, preview),
            ],
          ],
        );
      },
    ),
    buttons: const <(String, bool, VoidCallback?)>[('Kick', true, null), ('Cancel', false, null)],
  );
}
