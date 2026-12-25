import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import 'lists_parts.dart';
import 'rcon_table.dart';

/// Opens a compact dialog to manually add an ID or IP ban to the connected server.
/// Strictly validates duration (`banMinutes`) and never converts invalid input into a silent permanent ban.
void showAddManualBanDialog(BuildContext context, RconController controller) {
  var byIp = false;
  final targetCtl = TextEditingController();
  final minCtl = TextEditingController(text: '0');

  String? validationError() {
    final target = targetCtl.text.trim();
    if (target.isEmpty) {
      return 'Enter a SteamID or IP address.';
    }
    if (byIp && !isValidBanIpOrCidr(target)) {
      return 'Enter a valid IP address.';
    }
    if (!byIp && !rconBannableId(target) && SteamId.tryParse(target) == null) {
      return 'Enter a valid SteamID or GUID.';
    }
    if (banMinutes(minCtl.text) == null) {
      return banMinutesHint;
    }
    return null;
  }

  final invalid = ValueNotifier<String?>(validationError());
  var touched = false;

  void submit(VoidCallback close) {
    touched = true;
    final err = validationError();
    invalid.value = err;
    if (err != null) {
      return;
    }
    final mins = banMinutes(minCtl.text)!;
    final target = targetCtl.text.trim();
    close();
    unawaited(controller.addManualBan(target, mins, byIp: byIp));
  }

  showSkinDialog(
    context,
    title: 'Add Ban',
    width: 400,
    submit: submit,
    busy: invalid,
    onClosed: () {
      targetCtl.dispose();
      minCtl.dispose();
      invalid.dispose();
    },
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final c = RehlswTheme.of(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        final minErr = banMinutes(minCtl.text) == null ? banMinutesHint : null;
        final shownErr = minErr ?? (touched ? validationError() : null);

        void recheck() {
          invalid.value = validationError();
          setLocal(() {});
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  height: m.heightSegmented,
                  child: IntrinsicWidth(
                    child: Segment(
                      'SteamID / GUID',
                      key: const ValueKey<String>('add-ban:kind-id'),
                      selected: !byIp,
                      onTap: () {
                        byIp = false;
                        recheck();
                      },
                    ),
                  ),
                ),
                SizedBox(width: m.px(4)),
                SizedBox(
                  height: m.heightSegmented,
                  child: IntrinsicWidth(
                    child: Segment(
                      'IP Address',
                      key: const ValueKey<String>('add-ban:kind-ip'),
                      selected: byIp,
                      onTap: () {
                        byIp = true;
                        recheck();
                      },
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: m.px(8)),
            Label(byIp ? 'IP address:' : 'SteamID or GUID:', style: t.secondary, color: c.textSecondary),
            SizedBox(height: m.px(4)),
            SkinField(
              key: const ValueKey<String>('add-ban:target'),
              controller: targetCtl,
              autofocus: true,
              placeholder: byIp ? '203.0.113.10' : 'STEAM_0:1:12345',
              maxLength: 64,
              onChanged: (_) {
                touched = true;
                recheck();
              },
              onSubmitted: (_) => submit(close),
            ),
            SizedBox(height: m.px(8)),
            Label('Minutes (0 = permanent):', style: t.secondary, color: c.textSecondary),
            SizedBox(height: m.px(4)),
            SkinField(
              key: const ValueKey<String>('add-ban:minutes'),
              controller: minCtl,
              width: 100,
              maxLength: 7,
              onChanged: (_) => recheck(),
              onSubmitted: (_) => submit(close),
            ),
            if (shownErr != null) ...<Widget>[
              SizedBox(height: m.px(6)),
              Label(shownErr, key: const ValueKey<String>('add-ban:error'), style: t.secondary, color: c.pingBad),
            ],
          ],
        );
      },
    ),
    buttons: const <(String, bool, VoidCallback?)>[('Add Ban', true, null), ('Cancel', false, null)],
  );
}

/// Bans tab content: compact filter input + sortable Bans table with right-click context menu.
class RconBansView extends StatelessWidget {
  const RconBansView({
    super.key,
    required this.controller,
    required this.filterController,
    required this.filteredBans,
    required this.selectedBanKey,
    required this.onFilterChanged,
    required this.onSelect,
    this.onUnbanBan,
  });

  final RconController controller;
  final TextEditingController filterController;
  final List<RconBan> filteredBans;
  final String selectedBanKey;
  final VoidCallback onFilterChanged;
  final ValueChanged<RconBan> onSelect;
  final ValueChanged<RconBan>? onUnbanBan;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final on = controller.connected;
    final selectedIdx = filteredBans.indexWhere((b) => '${b.kind}|${b.value}' == selectedBanKey);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (on && controller.bans.isNotEmpty)
          Container(
            height: m.px(24),
            padding: EdgeInsets.symmetric(horizontal: m.px(6)),
            decoration: BoxDecoration(
              color: c.sidebar,
              border: Border(bottom: BorderSide(color: c.separator)),
            ),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: m.px(180),
                  child: SkinField(
                    key: const ValueKey<String>('rcon:bans-filter'),
                    controller: filterController,
                    placeholder: 'Filter bans',
                    heightPx: m.px(18),
                    maxLength: 80,
                    onChanged: (_) => onFilterChanged(),
                  ),
                ),
                SizedBox(width: m.px(8)),
                Label(
                  '${filteredBans.length} / ${controller.bans.length}',
                  style: t.secondary,
                  color: c.textMuted,
                  raw: true,
                ),
              ],
            ),
          ),
        Expanded(
          child: RconTable(
            key: const ValueKey<String>('rcon:bans-table'),
            columns: <(String, double, bool)>[
              ('Type', m.px(50), false),
              ('Ban', m.px(220), false),
              ('Info', 0.0, false),
            ],
            rows: <List<String>>[
              for (final b in filteredBans) <String>[b.kind, b.value, b.info],
            ],
            selected: selectedIdx,
            onSelect: (i) {
              if (i >= 0 && i < filteredBans.length) {
                onSelect(filteredBans[i]);
              }
            },
            onMenu: (i, at) {
              if (i < 0 || i >= filteredBans.length) {
                return;
              }
              final b = filteredBans[i];
              onSelect(b);
              showMenuAt(context, at, <MenuEntry>[
                MenuEntry(
                  'Copy',
                  onTap: () => unawaited(Clipboard.setData(ClipboardData(text: b.value))),
                ),
                if (onUnbanBan != null)
                  MenuEntry(
                    'Unban',
                    enabled: on && !controller.busy,
                    onTap: () => onUnbanBan!(b),
                  ),
              ], minWidth: 140);
            },
            hint: !on
                ? 'Connect to list the bans.'
                : (controller.bans.isEmpty
                    ? controller.bansHint
                    : (filteredBans.isEmpty ? 'No bans match the filter.' : null)),
          ),
        ),
      ],
    );
  }
}

/// Bottom bar for the Bans tab: Refresh, Unban, Add Ban...
class RconBansBottomBar extends StatelessWidget {
  const RconBansBottomBar({
    super.key,
    required this.controller,
    required this.hasSelection,
    required this.onUnban,
  });

  final RconController controller;
  final bool hasSelection;
  final VoidCallback onUnban;

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final on = controller.connected && !controller.busy;
    return ClipRow(
      children: <Widget>[
        SkinButton(label: 'Refresh', onTap: on ? () => unawaited(controller.loadBans()) : null),
        SizedBox(width: m.spaceButtonGap),
        SkinButton(key: const ValueKey<String>('rcon:unban'), label: 'Unban', onTap: on && hasSelection ? onUnban : null),
        SizedBox(width: m.spaceButtonGap),
        SkinButton(
          key: const ValueKey<String>('rcon:add-ban'),
          label: 'Add Ban...',
          onTap: on ? () => showAddManualBanDialog(context, controller) : null,
        ),
      ],
    );
  }
}
