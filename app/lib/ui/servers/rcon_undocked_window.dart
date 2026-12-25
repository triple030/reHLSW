import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/rcon.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart' show FloatingPanel, TitleBar;
import '../window/window_views.dart';
import 'rcon_chat_tab.dart';
import 'rcon_console_tab.dart';

/// Current split ratio (20%..90%) for the undocked Console + Chat window (persisted per controller store).
double rconUndockedSplitRatio = 0.65;

/// Active single-window/overlay undocked console entries keyed by controller identity to prevent duplicates.
final Map<String, ({OverlayEntry entry, VoidCallback close})> _openUndockedOverlays =
    <String, ({OverlayEntry entry, VoidCallback close})>{};

String _undockedKey(RconController controller) => 'rcon-undocked:${identityHashCode(controller)}';

String _undockedTitle(RconController controller) {
  final row = controller.row;
  return row == null ? 'RCON Console & Chat' : 'RCON Console & Chat - ${row.address}';
}

/// Closes any open undocked Console & Chat overlay or native window attached to [controller].
void closeUndockedConsoleWindow(RconController controller) {
  final keyId = _undockedKey(controller);
  final open = _openUndockedOverlays.remove(keyId);
  open?.close();
  final kind = WindowViews.instance.optionsOf(keyId);
  if (kind != null) {
    final viewId = WindowViews.instance.optionsView(kind);
    if (viewId != null) {
      unawaited(NativeWindow.view(viewId).close());
    }
    WindowViews.instance.dialogGone(kind);
  }
}

/// Opens the non-modal resizable "Console & Chat" window (native non-modal desktop window when multi-window is active,
/// or a non-modal draggable/resizable floating panel in single-window/test mode).
Future<void> openUndockedConsoleWindow(
  BuildContext context, {
  required RconController controller,
}) async {
  rconUndockedSplitRatio = controller.undockedSplitRatio;
  final title = _undockedTitle(controller);
  final keyId = _undockedKey(controller);
  await runInDialogWindow(
    context,
    title: title,
    size: const Size(860, 560),
    minSize: const Size(520, 360),
    // Using optionsOf opens a non-modal window so the main server browser stays usable.
    optionsOf: keyId,
    run: (hostCtx) {
      final existing = _openUndockedOverlays[keyId];
      if (existing != null && existing.entry.mounted) {
        return Future<void>.value();
      }
      _openUndockedOverlays.remove(keyId);
      final done = Completer<void>();
      final overlay = Overlay.of(hostCtx);
      late OverlayEntry entry;
      var open = true;
      void close() {
        if (!open) {
          return;
        }
        open = false;
        if (identical(_openUndockedOverlays[keyId]?.entry, entry)) {
          _openUndockedOverlays.remove(keyId);
        }
        if (entry.mounted) {
          entry.remove();
          entry.dispose();
        }
        if (!done.isCompleted) {
          done.complete();
        }
      }

      void onDisposed() {
        if (!open) {
          return;
        }
        open = false;
        if (identical(_openUndockedOverlays[keyId]?.entry, entry)) {
          _openUndockedOverlays.remove(keyId);
        }
        if (!done.isCompleted) {
          done.complete();
        }
        scheduleMicrotask(() {
          if (entry.mounted) {
            entry.remove();
            entry.dispose();
          }
        });
      }

      entry = OverlayEntry(
        builder: (_) => OpenerTheme(
          from: hostCtx,
          listExtra: false,
          child: _UndockedConsoleShell(
            controller: controller,
            initialTitle: title,
            hosted: DialogHost.of(hostCtx),
            onClose: close,
            onDisposed: onDisposed,
          ),
        ),
      );
      _openUndockedOverlays[keyId] = (entry: entry, close: close);
      overlay.insert(entry);
      return done.future;
    },
  );
}

class _UndockedConsoleShell extends StatefulWidget {
  const _UndockedConsoleShell({
    required this.controller,
    required this.initialTitle,
    required this.hosted,
    required this.onClose,
    required this.onDisposed,
  });

  final RconController controller;
  final String initialTitle;
  final bool hosted;
  final VoidCallback onClose;
  final VoidCallback onDisposed;

  @override
  State<_UndockedConsoleShell> createState() => _UndockedConsoleShellState();
}

class _UndockedConsoleShellState extends State<_UndockedConsoleShell> {
  late double _ratio = widget.controller.undockedSplitRatio.clamp(0.20, 0.90);
  Size _overlaySize = const Size(860, 540);
  final TextEditingController _cmd = TextEditingController();
  final TextEditingController _chat = TextEditingController();
  late final FocusNode _cmdFocus = FocusNode(debugLabel: 'undocked cmd', onKeyEvent: _cmdKey);
  final FocusNode _chatFocus = FocusNode(debugLabel: 'undocked chat');
  late String _lastNativeTitle = widget.initialTitle;
  bool _renameScheduled = false;

  void _syncNativeTitle(BuildContext context, RconController ctl) {
    if (!widget.hosted) {
      return;
    }
    final next = _undockedTitle(ctl);
    if (next == _lastNativeTitle || _renameScheduled) {
      return;
    }
    _renameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _renameScheduled = false;
      if (!mounted) {
        return;
      }
      final row = widget.controller.row;
      final latest = _undockedTitle(widget.controller);
      if (latest == _lastNativeTitle) {
        return;
      }
      _lastNativeTitle = latest;
      if (row == null) {
        unawaited(NativeWindow.of(context).rename('RCON Console & Chat'));
      } else {
        unawaited(
          NativeWindow.of(context).rename(
            'RCON Console & Chat - {server}',
            fill: <String, String>{'server': row.address},
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.onDisposed();
    _cmd.dispose();
    _chat.dispose();
    _cmdFocus.dispose();
    _chatFocus.dispose();
    super.dispose();
  }

  KeyEventResult _cmdKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (e.logicalKey == LogicalKeyboardKey.tab && widget.controller.connected && _cmd.text.trim().isNotEmpty) {
      applyRconCompletion(widget.controller, _cmd);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp || e.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (!widget.controller.hasSessionHistory) {
        return KeyEventResult.ignored;
      }
      final t = e.logicalKey == LogicalKeyboardKey.arrowUp
          ? widget.controller.historyUp(current: _cmd.text)
          : widget.controller.historyDown(current: _cmd.text);
      _cmd.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _sendCmd() {
    final text = _cmd.text;
    if (text.trim().isEmpty || !widget.controller.connected) {
      return;
    }
    _cmd.clear();
    unawaited(widget.controller.send(text));
  }

  void _sendChat() {
    final text = _chat.text;
    if (text.trim().isEmpty || !widget.controller.connected) {
      return;
    }
    _chat.clear();
    unawaited(widget.controller.sendChat(text));
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ctl = widget.controller;

    final content = ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final title = _undockedTitle(ctl);
        _syncNativeTitle(context, ctl);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TitleBar(
              title: title,
              draggable: true,
              onClose: widget.onClose,
            ),
          Container(
            height: m.px(26),
            padding: EdgeInsets.symmetric(horizontal: m.px(10)),
            decoration: BoxDecoration(
              color: c.sidebar,
              border: Border(
                top: BorderSide(color: c.separator),
                bottom: BorderSide(color: c.separator),
              ),
            ),
            child: Row(
              children: <Widget>[
                StatusDot(ctl.connected ? c.pingGood : c.offline),
                SizedBox(width: m.px(6)),
                Expanded(
                  child: Label(
                    ctl.connected ? (ctl.status.isEmpty ? 'Connected' : ctl.status) : 'Disconnected',
                    style: t.secondary,
                    color: c.textSecondary,
                    ellipsis: true,
                  ),
                ),
                SizedBox(width: m.px(8)),
                SkinButton(
                  key: const ValueKey<String>('rcon-undocked:close'),
                  label: 'Close',
                  heightPx: m.px(18),
                  onTap: widget.onClose,
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                const handleW = 6.0;
                final usable = math.max(0.0, box.maxWidth - handleW);
                final leftMin = usable >= 420.0 ? 220.0 : usable * 0.5;
                final rightMin = usable >= 420.0 ? 200.0 : usable - leftMin;
                final leftMax = math.max(leftMin, usable - rightMin);
                final leftW = (usable * _ratio).clamp(leftMin, leftMax);
                final rightW = math.max(0.0, usable - leftW);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(
                      width: leftW,
                      child: Padding(
                        padding: EdgeInsets.all(m.px(6)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: c.input,
                                  borderRadius: BorderRadius.circular(m.px(4)),
                                  border: Border.all(color: c.separator),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: RconConsoleView(
                                  controller: ctl,
                                  showUndock: false,
                                ),
                              ),
                            ),
                            SizedBox(height: m.px(6)),
                            SizedBox(
                              height: m.heightButton,
                              child: LayoutBuilder(
                                builder: (ctx, bBox) {
                                  final showExtras = bBox.maxWidth >= m.px(320);
                                  return Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: SkinField(
                                          key: const ValueKey<String>('rcon-undocked:input'),
                                          controller: _cmd,
                                          focusNode: _cmdFocus,
                                          placeholder: ctl.connected ? 'Command' : '',
                                          enabled: ctl.connected,
                                          maxLength: 500,
                                          heightPx: m.heightButton,
                                          onSubmitted: (_) {
                                            _sendCmd();
                                            _cmdFocus.requestFocus();
                                          },
                                        ),
                                      ),
                                      if (showExtras) ...<Widget>[
                                        SizedBox(width: m.px(4)),
                                        SkinButton(
                                          label: 'Complete',
                                          minWidth: 56,
                                          onTap: ctl.connected ? () => applyRconCompletion(ctl, _cmd) : null,
                                        ),
                                        SizedBox(width: m.px(4)),
                                        Builder(
                                          builder: (bCtx) => SkinButton(
                                            label: 'History',
                                            minWidth: 48,
                                            onTap: ctl.connected ? () => showRconHistoryMenu(bCtx, ctl, _cmd, _cmdFocus) : null,
                                          ),
                                        ),
                                      ],
                                      SizedBox(width: m.px(4)),
                                      SkinButton(
                                        key: const ValueKey<String>('rcon-undocked:send'),
                                        label: 'Send',
                                        kind: ButtonKind.primary,
                                        minWidth: 54,
                                        onTap: ctl.connected ? _sendCmd : null,
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                        key: const ValueKey<String>('rcon-undocked:splitter'),
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (d) {
                          if (usable <= 0) {
                            return;
                          }
                          setState(() {
                            final nextLeft = (leftW + d.delta.dx).clamp(leftMin, leftMax);
                            _ratio = (nextLeft / usable).clamp(0.20, 0.90);
                            rconUndockedSplitRatio = _ratio;
                            ctl.setUndockedSplitRatio(_ratio);
                          });
                        },
                        child: Container(
                          width: handleW,
                          color: c.sidebar,
                          alignment: Alignment.center,
                          child: Container(width: 1, color: c.separator),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: rightW,
                      child: Padding(
                        padding: EdgeInsets.all(m.px(6)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Padding(
                              padding: EdgeInsets.only(bottom: m.px(4)),
                              child: Label('Chat', style: t.bodyBold, color: c.text),
                            ),
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: c.input,
                                  borderRadius: BorderRadius.circular(m.px(4)),
                                  border: Border.all(color: c.separator),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: RconChatView(controller: ctl),
                              ),
                            ),
                            SizedBox(height: m.px(6)),
                            SizedBox(
                              height: m.heightButton,
                              child: RconChatBottomBar(
                                controller: ctl,
                                input: _chat,
                                focusNode: _chatFocus,
                                onSend: _sendChat,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
        );
      },
    );

    if (widget.hosted) {
      return DefaultTextStyle(
        style: t.body.copyWith(color: c.text),
        child: ModalKeys(
          onKey: (e) {
            if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
              widget.onClose();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: ColoredBox(key: const ValueKey<String>('rcon-undocked-window'), color: c.list, child: content),
        ),
      );
    }

    // Non-modal draggable & resizable floating panel in single-window/test mode (no blocking ModalScrim).
    return DefaultTextStyle(
      style: t.body.copyWith(color: c.text),
      child: LayoutBuilder(
        builder: (context, screen) {
          final maxW = math.max(520.0, screen.maxWidth - 24);
          final maxH = math.max(340.0, screen.maxHeight - 24);
          final w = _overlaySize.width.clamp(520.0, maxW).toDouble();
          final h = _overlaySize.height.clamp(340.0, maxH).toDouble();
          return FloatingPanel(
            width: w,
            height: h,
            child: ModalKeys(
              onKey: (e) {
                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                  widget.onClose();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Container(
                key: const ValueKey<String>('rcon-undocked-window'),
                decoration: BoxDecoration(
                  color: c.list,
                  borderRadius: BorderRadius.circular(m.px(6)),
                  border: Border.all(color: c.separator),
                  boxShadow: dialogShadows(c),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(child: content),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeUpLeftDownRight,
                        child: GestureDetector(
                          key: const ValueKey<String>('rcon-undocked:resize'),
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (d) {
                            setState(() {
                              _overlaySize = Size(
                                (_overlaySize.width + d.delta.dx).clamp(520.0, maxW),
                                (_overlaySize.height + d.delta.dy).clamp(340.0, maxH),
                              );
                            });
                          },
                          child: const SizedBox(width: 14, height: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
