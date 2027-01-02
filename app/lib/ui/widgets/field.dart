import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/mono.dart';
import '../../theme/theme.dart';
import 'controls.dart';
import 'kit_box.dart';
import 'menus.dart';

/// Text field (radius 4, input fill); [width] in design px, null stretches; placeholder when empty.
class SkinField extends StatefulWidget {
  const SkinField({
    super.key,
    required this.controller,
    this.placeholder = '',
    this.width,
    this.onChanged,
    this.onSubmitted,
    this.maxLength = 200,
    this.focusNode,
    this.autofocus = false,
    this.obscure = false,
    this.heightPx,
    this.showEnd = false,
    this.lines = false,
    this.enabled = true,
    this.prefix,
    this.monospace = false,
    this.fillColor,
    this.focusFillColor,
    this.borderColor,
    this.hoverBorderColor,
    this.focusBorderColor,
    this.placeholderColor,
    this.placeholderEllipsis = false,
    this.disabledOpacity,
    this.digitsOnly = false,
    this.keyboardType,
    this.frameless = false,
    this.textAlign = TextAlign.left,
    this.padding,
    this.rows = 1,
  });

  /// Visible wrapped text rows (1 = single-line field; >1 = fixed-height wrapping field with newlines normalized to spaces).
  final int rows;

  /// Omits outer frame, border, and fill so a parent control can draw a shared border (e.g. split range input).
  final bool frameless;

  /// Horizontal text and placeholder alignment inside the field.
  final TextAlign textAlign;

  /// Optional custom inner padding (overrides default skin field padding when non-null).
  final EdgeInsetsGeometry? padding;

  /// Restricts typed and pasted input to ASCII decimal digits (`0-9`).
  final bool digitsOnly;

  /// Optional software keyboard type (defaults to [TextInputType.number] when [digitsOnly] is true).
  final TextInputType? keyboardType;

  /// Off: no click, focus or typing; the look's disabled field (12 R18b).
  final bool enabled;

  /// Optional leading prefix widget drawn inside the left edge of the field (e.g. a console `>` prompt).
  final Widget? prefix;

  /// Draws typed input text in the theme's monospace face while keeping the placeholder in the UI face.
  final bool monospace;

  /// Optional recessed fill and explicit border overrides (leave null for default skin tokens).
  final Color? fillColor;
  final Color? focusFillColor;
  final Color? borderColor;
  final Color? hoverBorderColor;
  final Color? focusBorderColor;
  final Color? placeholderColor;

  /// Clips an overflowing placeholder with an ellipsis when opted in.
  final bool placeholderEllipsis;

  /// Opacity when [enabled] is false on non-kit skins (defaults to 0.5).
  final double? disabledOpacity;

  /// Address fields (05 L17 "one or many"): a pasted list keeps its line breaks as blanks; a one line field drops them,
  /// so two lines ran together into one bad address.
  final bool lines;

  /// Path fields: while the field has no focus the end of the text stays in view (the file name).
  final bool showEnd;

  /// Password fields: the text shown as dots.
  /// Height in logical px (a bar's button height, design: the rcon command field 21 like Send); null: the field height.
  final double? heightPx;
  final bool obscure;

  final bool autofocus;

  final TextEditingController controller;
  final String placeholder;
  final double? width;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final int maxLength;
  final FocusNode? focusNode;

  @override
  State<SkinField> createState() => _SkinFieldState();
}

class _SkinFieldState extends State<SkinField> {
  late final FocusNode _own = FocusNode(debugLabel: 'field');
  FocusNode get _focus => widget.focusNode ?? _own;
  bool _hover = false;
  final GlobalKey<EditableTextState> _edit = GlobalKey<EditableTextState>();
  Offset _dragFrom = Offset.zero;

  RenderEditable? get _render => _edit.currentState?.renderEditable;

  /// [lines] fields: Ctrl+V, Cmd+V and Shift+Insert paste through [_pasteLines] (the nearest shortcut wins).
  /// On web, native DOM paste handles Ctrl+V directly without calling Clipboard.getData.
  Widget _withLinePaste(Widget child) => (!widget.lines && widget.rows <= 1) || kIsWeb
      ? child
      : Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.keyV, control: true): _PasteLines(),
            SingleActivator(LogicalKeyboardKey.keyV, meta: true): _PasteLines(),
            SingleActivator(LogicalKeyboardKey.insert, shift: true): _PasteLines(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              _PasteLines: CallbackAction<_PasteLines>(onInvoke: (_) => unawaited(_paste())),
            },
            child: child,
          ),
        );

  /// Paste at the caret: [lines] fields take line breaks and tabs as one blank each run, others drop line breaks.
  Future<void> _paste() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on Object {
      return;
    }
    final raw = data?.text;
    if (raw == null || !mounted) {
      return;
    }
    _put((widget.lines || widget.rows > 1) ? raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim() : raw.replaceAll(RegExp(r'[\r\n]'), ''));
  }

  /// [add] in place of the marked text, within maxLength.
  void _put(String add) {
    final clean = widget.digitsOnly ? add.replaceAll(RegExp(r'[^0-9]'), '') : add;
    final v = widget.controller.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final before = v.text.substring(0, sel.start), after = v.text.substring(sel.end);
    final room = widget.maxLength - before.length - after.length;
    final put = room <= 0 ? '' : (clean.length > room ? clean.substring(0, room) : clean);
    widget.controller.value = TextEditingValue(text: '$before$put$after', selection: TextSelection.collapsed(offset: before.length + put.length));
    widget.onChanged?.call(widget.controller.text);
  }

  /// Right click: the Windows edit menu (13 S56c).
  /// On web, skip Clipboard.getData here so right-click never triggers a permission prompt or NotAllowedError.
  Future<void> _menu(Offset at) async {
    _focus.requestFocus();
    final canPaste = kIsWeb ? true : ((await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '').isNotEmpty;
    if (!mounted || !widget.enabled) {
      return;
    }
    final v = widget.controller.value;
    final marked = v.selection.isValid && !v.selection.isCollapsed;
    final copy = marked && !widget.obscure;
    String text() => widget.controller.value.selection.textInside(widget.controller.text);
    MenuEntry item(String label, String id, bool on, VoidCallback run) =>
        MenuEntry(label, key: ValueKey<String>('field-menu:$id'), enabled: on, onTap: run);
    showMenuAt(context, at, <MenuEntry>[
      item('Cut', 'cut', copy, () {
        unawaited(Clipboard.setData(ClipboardData(text: text())));
        _put('');
      }),
      item('Copy', 'copy', copy, () => unawaited(Clipboard.setData(ClipboardData(text: text())))),
      item('Paste', 'paste', canPaste, () => unawaited(_paste())),
      item('Delete', 'delete', marked, () => _put('')),
      const MenuEntry.separator(),
      item('Select all', 'all', v.text.isNotEmpty, () {
        widget.controller.selection = TextSelection(baseOffset: 0, extentOffset: widget.controller.text.length);
        _focus.requestFocus();
      }),
    ], hostFocus: _focus);
  }

  Duration? _lastDown;
  Offset _lastAt = Offset.zero;

  /// A click puts the caret there (EditableText alone takes no clicks); a second click at the same place takes the word.
  /// No double tap recogniser: it would hold every click back.
  void _caret(Offset at) {
    _focus.requestFocus();
    final now = monoNow();
    final again = _lastDown != null && now - _lastDown! < const Duration(milliseconds: 400) && (at - _lastAt).distance < 4;
    _lastDown = again ? null : now;
    _lastAt = at;
    if (again) {
      _render?.selectWordsInRange(from: at, cause: SelectionChangedCause.doubleTap);
    } else {
      _render?.selectPositionAt(from: at, cause: SelectionChangedCause.tap);
    }
  }

  bool _wasEmpty = true;
  late List<TextInputFormatter> _formatters = _buildFormatters();

  List<TextInputFormatter> _buildFormatters() => <TextInputFormatter>[
    if (widget.digitsOnly) FilteringTextInputFormatter.digitsOnly,
    if (widget.rows > 1) const _SingleLineSpaceFormatter(),
    LengthLimitingTextInputFormatter(widget.maxLength),
  ];

  @override
  void initState() {
    super.initState();
    _wasEmpty = widget.controller.text.isEmpty;
    _focus.addListener(_onFocus);
    widget.controller.addListener(_onText);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focus.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(SkinField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _own).removeListener(_onFocus);
      _focus.addListener(_onFocus);
    }
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
      _wasEmpty = widget.controller.text.isEmpty;
    }
    if (old.maxLength != widget.maxLength || old.digitsOnly != widget.digitsOnly || old.rows != widget.rows) {
      _formatters = _buildFormatters();
    }
    if (!widget.enabled && _focus.hasFocus) {
      _focus.unfocus();
    }
  }

  void _onFocus() {
    if (!mounted) {
      return;
    }
    setState(() {});
    _bringEndIfNeeded();
  }

  void _onText() {
    if (!mounted) {
      return;
    }
    final empty = widget.controller.text.isEmpty;
    if (empty != _wasEmpty) {
      _wasEmpty = empty;
      setState(() {});
    }
    _bringEndIfNeeded();
  }

  void _bringEndIfNeeded() {
    if (widget.showEnd && !_focus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_focus.hasFocus) {
          _edit.currentState?.bringIntoView(TextPosition(offset: widget.controller.text.length));
        }
      });
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    widget.controller.removeListener(_onText);
    _own.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final on = widget.enabled;
    final hover = on && _hover;
    final restBorder = widget.borderColor ?? c.inputBorder;
    final hovBorder = widget.hoverBorderColor ?? c.inputBorderHover;
    final focBorder = widget.focusBorderColor ?? c.inputBorderFocus;
    final border = _focus.hasFocus ? focBorder : (hover ? hovBorder : restBorder);
    final fill = (_focus.hasFocus ? widget.focusFillColor : null) ?? widget.fillColor ?? c.input;
    // a kit skin: the Field part of the state (13 S87)
    final kit = widget.frameless
        ? null
        : c.kit?.pick('Field', <String, String>{'State': !on ? 'Disabled' : (_focus.hasFocus ? 'Focus' : (hover ? 'Hover' : 'Rest'))});
    final kitTextPick = widget.frameless
        ? c.kit?.pick('Field', <String, String>{'State': !on ? 'Disabled' : 'Rest'})
        : kit;
    final value = kitTextPick?.text(c, 'Value');
    Widget wrap(Widget w) => kit == null ? w : KitBox(set: 'Field', pick: kit, skip: const <String>{'caret'}, child: w);
    // Original theme: the pixel face at its own size on whole pixels (13 S22); 2003: the old field, text 5 px in on
    // the baseline 16, a 1 px white caret (13 S97b)
    final kitStyle = value == null ? (widget.monospace ? t.mono : t.body) : kitTextStyle(context, value, t.body);
    final pixel = PixelFont.isPixel(kitStyle);
    final px2003 = pixel && c.kit?.classic == '2003';
    final editStyle = pixel
        ? PixelFont.resolve(px2003 ? kitStyle.copyWith(fontSize: 13, height: 15 / 13) : kitStyle)
        : (widget.monospace ? t.mono : t.body);
    Widget snap(Widget w) => pixel ? PixelSnap(loose: false, child: w) : w;
    final offOpacity = widget.disabledOpacity ?? 0.5;
    // off: the plain field faded as the kit's disabled field (opacity 0.5 unless overridden)
    Widget fade(Widget w) => on || kit != null || offOpacity >= 1.0 ? w : Opacity(opacity: offOpacity, child: w);
    final ink = !on ? c.textDisabled : (px2003 ? (c.role('text/white') ?? c.text) : c.text);
    final centered = widget.textAlign == TextAlign.center;
    final multiRow = widget.rows > 1;
    final stackAlign = (px2003 || multiRow)
        ? (centered ? Alignment.topCenter : Alignment.topLeft)
        : (centered ? Alignment.center : Alignment.centerLeft);
    final fieldStack = Stack(
      alignment: stackAlign,
      children: <Widget>[
        if (widget.controller.text.isEmpty)
          IgnorePointer(
            child: Label(
              widget.placeholder,
              style: value == null ? t.body : kitTextStyle(context, value, t.body),
              color: widget.placeholderColor ?? c.textMuted,
              ellipsis: widget.placeholderEllipsis,
            ),
          ),
        ExcludeFocus(
          excluding: !on,
          child: _withLinePaste(
            EditableText(
              key: _edit,
              rendererIgnoresPointer: true,
              controller: widget.controller,
              focusNode: _focus,
              style: editStyle.copyWith(color: ink),
              textAlign: widget.textAlign,
              readOnly: !on,
              cursorColor: px2003 ? (c.role('text/white') ?? c.text) : c.text,
              cursorWidth: px2003 ? 1 : 2,
              cursorHeight: px2003 ? 14 : null,
              backgroundCursorColor: c.textMuted,
              selectionColor: c.selection,
              minLines: multiRow ? widget.rows : 1,
              maxLines: multiRow ? widget.rows : 1,
              obscureText: widget.obscure,
              obscuringCharacter: '\u2022',
              keyboardType: widget.keyboardType ?? (widget.digitsOnly ? TextInputType.number : (multiRow ? TextInputType.text : null)),
              inputFormatters: _formatters,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
            ),
          ),
        ),
      ],
    );
    return MouseRegion(
      cursor: on ? SystemMouseCursors.text : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (d) => _caret(d.globalPosition) : null,
        onSecondaryTapUp: on ? (d) => unawaited(_menu(d.globalPosition)) : null,
        onPanStart: on ? (d) => _dragFrom = d.globalPosition : null,
        onPanUpdate: on ? (d) => _render?.selectPositionAt(from: _dragFrom, to: d.globalPosition, cause: SelectionChangedCause.drag) : null,
        child: fade(wrap(Container(
          width: widget.width == null ? null : m.px(widget.width!),
          height: widget.heightPx ?? (multiRow ? m.px(22 + 16 * (widget.rows - 1)) : m.heightField),
          padding: widget.padding ??
              (px2003
                  ? (widget.frameless
                      ? const EdgeInsets.fromLTRB(2, 3, 2, 0)
                      : (multiRow ? const EdgeInsets.fromLTRB(5, 4, 5, 3) : const EdgeInsets.fromLTRB(5, 4, 5, 0)))
                  : (widget.frameless
                      ? const EdgeInsets.symmetric(horizontal: 2)
                      : (multiRow
                          ? EdgeInsets.symmetric(horizontal: m.spaceFieldPad, vertical: m.px(5))
                          : EdgeInsets.symmetric(horizontal: m.spaceFieldPad)))),
          decoration: widget.frameless || kit != null
              ? null
              : (c.isBevel3d
                  ? BoxDecoration(
                      color: fill,
                      border: _focus.hasFocus
                          ? Border.all(
                              color: widget.focusBorderColor != null
                                  ? (focBorder.a > 0 ? focBorder : c.focus)
                                  : c.inputBorderFocus,
                            )
                          : c.bevelBorder(raised: false),
                    )
                  : c.themedBox(
                      color: fill,
                      radius: m.radiusField,
                      borderColor: _focus.hasFocus
                          ? focBorder
                          : (c.isWireframe1px ? (widget.borderColor ?? c.edge) : border),
                      raised: false,
                    )),
          alignment: stackAlign,
          child: snap(
            widget.prefix == null
                ? fieldStack
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      widget.prefix!,
                      SizedBox(width: m.px(6)),
                      Expanded(child: fieldStack),
                    ],
                  ),
          ),
        ))),
      ),
    );
  }
}

class _PasteLines extends Intent {
  const _PasteLines();
}

/// Normalizes CR/LF/TAB to spaces in wrapped command-line fields so Enter or multiline paste never stores newlines.
class _SingleLineSpaceFormatter extends TextInputFormatter {
  const _SingleLineSpaceFormatter();

  static final RegExp _ws = RegExp(r'[\r\n\t]+');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!_ws.hasMatch(newValue.text)) return newValue;
    final clean = newValue.text.replaceAll(_ws, ' ');
    final base = newValue.selection.baseOffset.clamp(0, clean.length);
    final extent = newValue.selection.extentOffset.clamp(0, clean.length);
    return TextEditingValue(
      text: clean,
      selection: TextSelection(baseOffset: base, extentOffset: extent),
    );
  }
}
