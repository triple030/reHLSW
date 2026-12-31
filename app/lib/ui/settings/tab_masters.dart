import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/host_bridge.dart' show GameOptionsBody, GamesFlows;
import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/settings_controller.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/list_keys.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../widgets/two_lines.dart';
import 'settings_window.dart' show SettingsWindow;

/// Master Servers tab of the Settings window (03 rule 61; design window-extra-settings-masters).
class SettingsMastersTab extends StatefulWidget {
  const SettingsMastersTab({super.key, required this.ctl, required this.iconOf});

  final SettingsController ctl;
  final String Function(String gameKey) iconOf;

  @override
  State<SettingsMastersTab> createState() => _SettingsMastersTabState();
}

class _SettingsMastersTabState extends State<SettingsMastersTab> {
  final TextEditingController _filter = TextEditingController();
  final FocusNode _editFocus = FocusNode();
  bool _showKey = false;
  late final TextEditingController _edit = TextEditingController(
    text: widget.ctl.selectedMaster.isSteamAll ? widget.ctl.steamKeyText : widget.ctl.masterEditText,
  );
  late final TextEditingController _feedUrl = TextEditingController(text: widget.ctl.feedUrlFieldText);
  String _loadedId = '';

  @override
  void initState() {
    super.initState();
    _loadedId = widget.ctl.selectedMaster.id;
  }

  @override
  void dispose() {
    _filter.dispose();
    _editFocus.dispose();
    _edit.dispose();
    _feedUrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SettingsMastersTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.ctl, widget.ctl)) {
      _showKey = false;
    }
  }

  void _syncEdit() {
    final ctl = widget.ctl;
    if (_filter.text != ctl.masterFilter) {
      _filter.value = TextEditingValue(text: ctl.masterFilter, selection: TextSelection.collapsed(offset: ctl.masterFilter.length));
    }
    final sel = ctl.selectedMaster;
    if (_loadedId != sel.id) {
      _loadedId = sel.id;
      _showKey = false;
      _edit.text = sel.isSteamAll ? ctl.steamKeyText : ctl.masterEditText;
      if (sel.isSteamAll) {
        _feedUrl.text = ctl.feedUrlFieldText;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncEdit();
    final ctl = widget.ctl;
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final games = ctl.filteredMasterGames;
    final sel = ctl.selectedMaster;
    final editable = sel.isSteamAll || ctl.selectedMasterSlot != null;
    // 13 S19c: the classic 2003 skin carries the buttons under the lists
    final classic = c.kit != null && hostHasDesktop;
    final lists = _lists(context, ctl, games, sel, editable);
    if (!classic) {
      return Padding(padding: EdgeInsets.fromLTRB(m.px(20), m.px(12), m.px(20), m.px(12)), child: lists);
    }
    Widget button(String label, VoidCallback onTap, {double? width}) => SizedBox(
      width: width,
      child: SkinButton(key: ValueKey<String>('settings:masters:$label'), label: label, minWidth: width ?? 80, heightPx: 24, onTap: onTap),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(m.px(20), m.px(12), m.px(20), m.px(12)),
      child: Column(
        key: const ValueKey<String>('settings:masters-body'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: lists),
          const SizedBox(height: 8),
          // one row; where it does not fit (13 S34) the buttons go under each other at the right
          WrapBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: 0,
            runSpacing: 4,
            children: <Widget>[
              WrapBar.inner(
                spacing: 4,
                runSpacing: 4,
                children: <Widget>[
                  button('New game...', () => unawaited(_newGame(context, ctl)), width: m.px(111)),
                  button('Delete game', ctl.deleteUserGame, width: m.px(111)),
                ],
              ),
              button('Config files', () {
                final open = GameOptionsBody.openUserGames;
                open == null ? ctl.setNote('No folder for game files.', error: true) : open();
              }),
            ],
          ),
        ],
      ),
    );
  }

  /// 13 S19d: New game... opens Add a game at step 5 (Advanced); the game shows at once.
  Future<void> _newGame(BuildContext context, SettingsController ctl) async {
    final lib = ctl.library;
    if (lib == null) {
      return;
    }
    final added = await GamesFlows(lib, ctl.settings).newGame(context, ctl.userDir, env: ctl.queryEnv);
    if (mounted && added != null) {
      ctl.setNote('$added added.');
    }
  }

  Widget _lists(BuildContext context, SettingsController ctl, List<MasterGameItem> games, MasterGameItem sel, bool editable) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return LayoutBuilder(
      builder: (context, outer) {
        // clamp when the window is narrower than the scaled columns (13 S34)
        final wantLeft = (m.px(226) * SettingsWindow.textRoom(m)).roundToDouble();
        final gapW = math.min(m.px(14), math.max(4.0, outer.maxWidth * 0.04));
        final maxLeft = math.min(math.max(242.0, (outer.maxWidth - gapW) * 0.54), math.max(80.0, outer.maxWidth - gapW - 140.0));
        final leftW = math.min(wantLeft, maxLeft);
        final logBox = ListWell(
          padding: EdgeInsets.all(m.px(8)),
          decoration: BoxDecoration(
            color: c.list,
            borderRadius: BorderRadius.circular(m.radiusControl),
            border: Border.all(color: c.separator),
          ),
          child: ScrollLane(
            builder: (context, sc) => ListView.builder(
              controller: sc,
              itemCount: ctl.masterLog.length,
              itemBuilder: (context, i) {
                final line = ctl.masterLog[i];
                final color = line.startsWith('[OK]')
                    ? c.pingGood
                    : line.startsWith('[FAIL]')
                    ? c.danger
                    : c.textSecondary;
                return Padding(
                  padding: EdgeInsets.only(bottom: m.px(2)),
                  child: PText(line, style: t.secondary.copyWith(color: color)),
                );
              },
            ),
          ),
        );
        List<Widget> rightChildren(double memoH, {required bool scroll}) => <Widget>[
          Label(sel.name, style: t.bodyBold, color: c.textSecondary, ellipsis: true),
          SizedBox(height: m.px(4)),
          if (sel.isSteamAll) ...<Widget>[
            if (hostHasDesktop) ...<Widget>[
              PText(
                ctl.hasBuiltInFeed
                    ? 'Built-in feed provides Steam server lists without a key. Optional Steam Web API key (domain: localhost) queries Valve directly.'
                    : 'Built-in feed is unavailable in self-builds. Add a Steam Web API key (domain: localhost) or a custom feed URL.',
                style: t.secondary.copyWith(color: c.textMuted),
              ),
              SizedBox(height: m.px(3)),
              Wrap(
                spacing: m.px(12).roundToDouble(),
                runSpacing: m.px(3).roundToDouble(),
                children: <Widget>[
                  _ApiKeyLink(onTap: ctl.openSteamApiKeyPage),
                  _RevokeKeyLink(onTap: ctl.openSteamApiKeyPage),
                ],
              ),
              SizedBox(height: m.px(5)),
              Label('Web API key', style: t.secondary, color: c.textMuted),
              SizedBox(height: m.px(3)),
              Row(
                children: <Widget>[
                  Expanded(
                    child: SkinField(
                      key: const ValueKey<String>('settings:masters-edit'),
                      controller: _edit,
                      obscure: !_showKey,
                      maxLength: 64,
                      placeholder: 'Paste your key here',
                    ),
                  ),
                  SizedBox(width: m.px(6)),
                  SkinButton(
                    key: const ValueKey<String>('settings:masters-show-key'),
                    label: _showKey ? 'Hide' : 'Show',
                    minWidth: 52,
                    onTap: () => setState(() => _showKey = !_showKey),
                  ),
                ],
              ),
              SizedBox(height: m.px(5)),
              Align(
                alignment: Alignment.centerLeft,
                child: CheckLabel(
                  'Session only (do not save to disk)',
                  key: const ValueKey<String>('settings:masters-session-only'),
                  checked: ctl.steamKeySessionOnly,
                  onChanged: (v) => ctl.setSteamKeySessionOnly(v, currentText: _edit.text),
                ),
              ),
              SizedBox(height: m.px(5)),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: CheckLabel(
                ctl.hasBuiltInFeed ? 'Use built-in Steam server feed' : 'Use custom Steam server feed',
                key: const ValueKey<String>('settings:masters-feed-enabled'),
                checked: ctl.feedEnabled,
                onChanged: (v) {
                  ctl.setFeedEnabled(v, customUrl: _feedUrl.text);
                  _feedUrl.text = ctl.feedUrlFieldText;
                },
              ),
            ),
            SizedBox(height: m.px(5)),
            Label('Feed URL', style: t.secondary, color: c.textMuted),
            SizedBox(height: m.px(3)),
            SkinField(
              key: const ValueKey<String>('settings:masters-feed-url'),
              controller: _feedUrl,
              enabled: ctl.feedEnabled,
              maxLength: 512,
              placeholder: ctl.hasBuiltInFeed ? ctl.defaultFeedUrl : 'https://...',
            ),
            SizedBox(height: m.px(2)),
            PText(
              ctl.feedDisabled
                  ? (ctl.hasBuiltInFeed
                      ? 'Built-in feed disabled. Check above to re-enable.'
                      : 'Steam server feed disabled. Check above to re-enable.')
                  : ctl.usingDefaultFeed
                  ? 'Built-in feed active (leave empty for default).'
                  : ctl.feedUrlText.trim().isNotEmpty
                  ? (ctl.hasBuiltInFeed
                      ? 'Custom feed URL active. Clear to restore built-in feed.'
                      : 'Custom feed URL active.')
                  : 'Built-in feed is unavailable in self-builds. Add a Steam Web API key or custom feed URL.',
              key: const ValueKey<String>('settings:masters-feed-status'),
              style: t.secondary.copyWith(color: c.textMuted),
            ),
          ] else ...<Widget>[
            if (sel.def != null && sel.def!.onlineSource.startsWith('valve:')) ...<Widget>[
              Row(
                children: <Widget>[
                  SkinButton(
                    key: const ValueKey<String>('settings:masters-steam-key'),
                    label: 'Steam Web API key...',
                    onTap: () => ctl.selectMasterByKey('steam:all'),
                  ),
                ],
              ),
              SizedBox(height: m.px(6)),
            ],
            Label('Master servers, comma separated', style: t.secondary, color: c.textMuted, ellipsis: true),
            SizedBox(height: m.px(4)),
            FieldWell(
              focus: _editFocus,
              height: memoH,
              padding: EdgeInsets.all(m.px(6)),
              decoration: BoxDecoration(
                color: c.list,
                borderRadius: BorderRadius.circular(m.radiusControl),
                border: Border.all(color: c.separator),
              ),
              child: EditableText(
                key: const ValueKey<String>('settings:masters-edit'),
                controller: _edit,
                focusNode: _editFocus,
                style: PixelFont.resolve(t.body).copyWith(color: editable ? c.text : c.textMuted),
                cursorColor: c.text,
                backgroundCursorColor: c.selection,
                selectionColor: c.selection,
                readOnly: !editable,
                maxLines: 4,
              ),
            ),
          ],
          SizedBox(height: m.px(8)),
          // a wider face never pushes the buttons out of the page
          if (sel.isSteamAll)
            Wrap(
              spacing: m.px(6).roundToDouble(),
              runSpacing: m.px(4).roundToDouble(),
              children: <Widget>[
                SkinButton(
                  key: const ValueKey<String>('settings:masters-apply'),
                  label: hostHasDesktop ? 'Save key' : 'Apply',
                  kind: ButtonKind.primary,
                  onTap: () {
                    if (_showKey) {
                      setState(() => _showKey = false);
                    }
                    ctl.applyMasters(_edit.text, feedUrl: ctl.feedDisabled ? 'off' : _feedUrl.text);
                    _feedUrl.text = ctl.feedUrlFieldText;
                  },
                ),
                if (hostHasDesktop)
                  SkinButton(
                    key: const ValueKey<String>('settings:masters-clear-key'),
                    label: 'Clear key',
                    onTap: () {
                      _edit.clear();
                      if (_showKey) {
                        setState(() => _showKey = false);
                      }
                      ctl.clearSteamKey();
                    },
                  ),
                SkinButton(
                  key: const ValueKey<String>('settings:masters-test'),
                  // the old app's name of this button
                  label: ctl.testingMasters ? 'Checking...' : 'Check connection',
                  onTap: ctl.testingMasters ? null : () => unawaited(ctl.testMasters(_edit.text, feedUrl: ctl.feedDisabled ? 'off' : _feedUrl.text)),
                ),
              ],
            )
          else
            Wrap(
              spacing: m.px(6).roundToDouble(),
              runSpacing: m.px(4).roundToDouble(),
              children: <Widget>[
                SkinButton(
                  key: const ValueKey<String>('settings:masters-apply'),
                  label: 'Apply',
                  kind: ButtonKind.primary,
                  onTap: editable ? () => ctl.applyMasters(_edit.text) : null,
                ),
                SkinButton(
                  key: const ValueKey<String>('settings:masters-default'),
                  label: 'Default',
                  onTap: editable
                      ? () {
                          ctl.resetMastersToDefault();
                          _edit.text = ctl.masterEditText;
                        }
                      : null,
                ),
                SkinButton(
                  key: const ValueKey<String>('settings:masters-test'),
                  // the old app's name of this button
                  label: ctl.testingMasters ? 'Checking...' : 'Check connection',
                  onTap: ctl.testingMasters ? null : () => unawaited(ctl.testMasters(_edit.text)),
                ),
              ],
            ),
          if (sel.isSteamAll) ...<Widget>[
            SizedBox(height: m.px(6)),
            Align(
              alignment: Alignment.centerLeft,
              child: CheckLabel(
                'Use shared fake-server blocklist',
                key: const ValueKey<String>('settings:masters-remote-banlist'),
                checked: ctl.remoteBanlist,
                onChanged: ctl.setRemoteBanlist,
              ),
            ),
            SizedBox(height: m.px(2)),
            PText(
              ctl.remoteBanlist && (ctl.remoteBanCount > 0 || ctl.localBanCount > 0)
                  ? 'Loaded bans: ${ctl.localBanCount} local, ${ctl.remoteBanCount} shared. Local allow-list and Hide fake servers always take precedence.'
                  : 'Local allow-list and Hide fake servers always take precedence.',
              key: const ValueKey<String>('settings:masters-remote-banlist-note'),
              style: t.secondary.copyWith(color: c.textMuted),
            ),
            if (hostHasDesktop) ...<Widget>[
              SizedBox(height: m.px(6)),
              PText(
                'Sent only to api.steampowered.com for GetServerList (never to any third party). Windows uses per-user DPAPI. Linux uses a 0600 file with local obfuscation (not an OS keyring), or use session-only mode.',
                style: t.secondary.copyWith(color: c.textMuted),
              ),
              SizedBox(height: m.px(3)),
              PText(
                'Risk: a key cannot log in, spend wallet funds, or accept/cancel trades. If leaked, it can manage your GSLTs, read trade/profile info, and burn your 100k/day quota. Never share it, and revoke anytime on Steam.',
                style: t.secondary.copyWith(color: c.textMuted),
              ),
            ],
          ] else ...<Widget>[
            SizedBox(height: m.px(8)),
            Label(ctl.masterProtocolNote, style: t.secondary, color: c.textMuted, ellipsis: true),
            if (ctl.isSteamGame) ...<Widget>[
              SizedBox(height: m.px(3)),
              _ApiKeyLink(onTap: ctl.openSteamApiKeyPage),
            ],
          ],
          SizedBox(height: m.px(8)),
          Label('Test result', style: t.secondary, color: c.textMuted, ellipsis: true),
          SizedBox(height: m.px(4)),
          if (scroll) SizedBox(height: m.px(80), child: logBox) else Expanded(child: logBox),
        ];
        final scrollRight = outer.maxHeight < m.px(sel.isSteamAll ? 560 : 290);
        final memoH = math.min(m.px(76), math.max(36.0, outer.maxHeight * (scrollRight ? 0.16 : 0.22)));
        // Right: selected game details, editor, buttons, test result log
        final right = scrollRight
            ? ScrollLane(
                builder: (context, rsc) => SingleChildScrollView(
                  controller: rsc,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rightChildren(memoH, scroll: true),
                  ),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rightChildren(memoH, scroll: false),
              );
        // a browser has the Steam feed alone: no list to choose from
        if (!hostHasDesktop) {
          return right;
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Left: filter + games list (the names grow with the text step, 13 S19g)
            SizedBox(
              width: leftW,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SkinField(
                    key: const ValueKey<String>('settings:masters-filter'),
                    controller: _filter,
                    placeholder: 'Filter games',
                    onChanged: ctl.setMasterFilter,
                  ),
                  SizedBox(height: m.px(6)),
                  Expanded(
                    child: ListWell(
                      decoration: BoxDecoration(
                        color: c.list,
                        borderRadius: BorderRadius.circular(m.radiusControl),
                        border: Border.all(color: c.separator),
                      ),
                      child: ScrollLane(
                        // 13 S19b (old NameList): arrows, Page, Home, End and type-ahead
                        builder: (context, sc) => ListKeys(
                          names: [for (final g in games) g.name],
                          selected: games.indexWhere((g) => g.id == sel.id),
                          onSelect: (i) {
                            final g = games[i];
                            ctl.selectMasterGame(g);
                            _loadedId = g.id;
                            if (_showKey) {
                              setState(() => _showKey = false);
                            }
                            _edit.text = g.isSteamAll ? ctl.steamKeyText : ctl.masterEditText;
                            if (g.isSteamAll) {
                              _feedUrl.text = ctl.feedUrlFieldText;
                            }
                          },
                          controller: sc,
                          rowHeight: m.px(18),
                          child: ListView.builder(
                          controller: sc,
                          padding: EdgeInsets.symmetric(vertical: c.kit != null ? 0 : m.px(2)),
                          itemCount: games.length,
                          itemBuilder: (context, i) {
                            final g = games[i];
                            final active = g.id == sel.id;
                            return ListRowTap(
                              key: ValueKey<String>('settings:master-game:${g.id}'),
                              onTap: () {
                                ctl.selectMasterGame(g);
                                _loadedId = g.id;
                                if (_showKey) {
                                  setState(() => _showKey = false);
                                }
                                _edit.text = g.isSteamAll ? ctl.steamKeyText : ctl.masterEditText;
                                if (g.isSteamAll) {
                                  _feedUrl.text = ctl.feedUrlFieldText;
                                }
                              },
                              builder: (context, s) {
                                Widget content(RehlswColors c) => Row(
                                  children: <Widget>[
                                    if (g.isSteamAll)
                                      SkinIcon(RehlswIcon.server, color: c.textSecondary)
                                    else
                                      GameIcon(widget.iconOf(g.iconKey), placeholder: true),
                                    SizedBox(width: m.px(5)),
                                    Expanded(child: Label(g.name, style: t.body, color: active ? c.text : c.textSecondary, ellipsis: true)),
                                  ],
                                );
                                // a kit skin: the ListRow part, white text on the strong selection (13 S92)
                                return kitRow(
                                      context,
                                      selected: active,
                                      hover: s == Pointer.hover,
                                      height: m.px(18),
                                      padding: EdgeInsets.symmetric(horizontal: m.px(7)),
                                      child: content,
                                    ) ??
                                    Container(
                                      height: m.px(18),
                                      margin: EdgeInsets.symmetric(horizontal: m.px(2)),
                                      padding: EdgeInsets.symmetric(horizontal: m.px(5)),
                                      decoration: BoxDecoration(
                                        color: active ? c.selection : (s == Pointer.hover ? c.hover : null),
                                        borderRadius: BorderRadius.circular(m.radiusRow),
                                      ),
                                      child: content(active && strongSelection(c) ? onStrongSelection(c) : c),
                                    );
                              },
                            );
                          },
                        ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: gapW),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}

class _ApiKeyLink extends StatelessWidget {
  const _ApiKeyLink({required this.onTap});

  final VoidCallback onTap;

  static const String _fullText = 'Get one: steamcommunity.com/dev/apikey';
  static const String _urlPart = 'steamcommunity.com/dev/apikey';

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final label = tr(_fullText);
    final idx = label.indexOf(_urlPart);
    final prefix = idx > 0 ? label.substring(0, idx) : '';
    final url = idx >= 0 ? label.substring(idx, idx + _urlPart.length) : label;
    final suffix = idx >= 0 && idx + _urlPart.length < label.length ? label.substring(idx + _urlPart.length) : '';
    final prefixColor = c.kit != null ? c.text : c.textMuted;
    final neutralSkin = c.kit == null;
    return Align(
      alignment: Alignment.centerLeft,
      child: Interactive(
        key: const ValueKey<String>('settings:steam-apikey-link'),
        cursor: SystemMouseCursors.click,
        onTap: onTap,
        builder: (context, s) {
          final hovered = s != Pointer.rest;
          final linkColor = hovered && neutralSkin ? c.text : c.link;
          final underlineColor = hovered ? linkColor : linkColor.withValues(alpha: 0.7);
          final linkStyle = t.secondary.copyWith(
            color: linkColor,
            decoration: TextDecoration.underline,
            decorationColor: underlineColor,
          );
          if (prefix.isEmpty && suffix.isEmpty) {
            return PText(url, raw: true, style: linkStyle);
          }
          return PText.rich(
            TextSpan(
              style: t.secondary.copyWith(color: prefixColor),
              children: <InlineSpan>[
                if (prefix.isNotEmpty) TextSpan(text: prefix),
                TextSpan(text: url, style: linkStyle),
                if (suffix.isNotEmpty) TextSpan(text: suffix),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RevokeKeyLink extends StatelessWidget {
  const _RevokeKeyLink({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final neutralSkin = c.kit == null;
    return Interactive(
      key: const ValueKey<String>('settings:steam-apikey-revoke-link'),
      cursor: SystemMouseCursors.click,
      onTap: onTap,
      builder: (context, s) {
        final hovered = s != Pointer.rest;
        final linkColor = hovered && neutralSkin ? c.text : c.link;
        final underlineColor = hovered ? linkColor : linkColor.withValues(alpha: 0.7);
        return PText(
          'Manage / revoke key',
          style: t.secondary.copyWith(
            color: linkColor,
            decoration: TextDecoration.underline,
            decorationColor: underlineColor,
          ),
        );
      },
    );
  }
}
