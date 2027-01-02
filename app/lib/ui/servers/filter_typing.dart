import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart';

import '../../core/servers_model.dart';
import 'players_filter_box.dart' show PlayersRangeController;

/// The Name and Map fields of a filter bar: their texts, and when a typed text reaches the model. On the web and with a
/// long list the model filters once the typing rests for [rest], so a key press never waits for the list.
class FilterTyping {
  FilterTyping(this.model)
    : name = TextEditingController(text: model.fName),
      map = TextEditingController(text: model.fMap),
      _lastModelName = model.fName,
      _lastModelMap = model.fMap,
      _clears = model.filterClears {
    model.addListener(_sync);
  }

  /// The pause after the last key before the list is filtered.
  static const Duration rest = Duration(milliseconds: 150);

  /// Shorter lists are filtered with every key.
  static const int longList = 2000;

  final ServersModel model;
  final TextEditingController name;
  final TextEditingController map;
  PlayersRangeController? _players;

  PlayersRangeController get players => _players ??= PlayersRangeController(model);

  Timer? _nameTimer;
  Timer? _mapTimer;
  String _lastModelName;
  String _lastModelMap;
  int _clears;

  bool get _waits => kIsWeb || model.sourceLength >= longList;

  void typeName(String v) {
    _nameTimer?.cancel();
    if (v.isEmpty || !_waits) {
      submitName(v);
    } else {
      _nameTimer = Timer(rest, () => submitName(v));
    }
  }

  void typeMap(String v) {
    _mapTimer?.cancel();
    if (v.isEmpty || !_waits) {
      submitMap(v);
    } else {
      _mapTimer = Timer(rest, () => submitMap(v));
    }
  }

  /// Enter, or the end of the pause.
  void submitName(String v) {
    _nameTimer?.cancel();
    _nameTimer = null;
    if (v != model.fName) {
      model.setFilters(name: v);
    }
  }

  void submitMap(String v) {
    _mapTimer?.cancel();
    _mapTimer = null;
    if (v != model.fMap) {
      model.setFilters(map: v);
    }
  }

  /// Immediately commits any pending debounced Name, Map, or Players Min/Max edits and cancels active timers.
  void flush() {
    _players?.flush();
    final pendingName = _nameTimer != null;
    final pendingMap = _mapTimer != null;
    _nameTimer?.cancel();
    _nameTimer = null;
    _mapTimer?.cancel();
    _mapTimer = null;
    final nextName = pendingName && name.text != model.fName ? name.text : null;
    final nextMap = pendingMap && map.text != model.fMap ? map.text : null;
    if (nextName == null && nextMap == null) {
      return;
    }
    final clears = model.filterClears;
    final game = model.game;
    final tab = model.tab;
    final oldName = model.fName;
    final oldMap = model.fMap;
    void commit() {
      if (model.isDisposed || model.filterClears != clears || model.game != game || model.tab != tab) {
        return;
      }
      final n = model.fName == oldName ? nextName : null;
      final m = model.fMap == oldMap ? nextMap : null;
      if (n != null || m != null) {
        model.setFilters(name: n, map: m);
      }
    }

    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      commit();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => commit());
    }
  }

  /// The fields follow the model when it changes a text (another game, Reset). Any other word of the model during the
  /// pause leaves alone what is being typed.
  void _sync() {
    final cleared = _clears != model.filterClears;
    _clears = model.filterClears;
    if (cleared || _lastModelName != model.fName) {
      _lastModelName = model.fName;
      _nameTimer?.cancel();
      _nameTimer = null;
      _put(name, model.fName);
    }
    if (cleared || _lastModelMap != model.fMap) {
      _lastModelMap = model.fMap;
      _mapTimer?.cancel();
      _mapTimer = null;
      _put(map, model.fMap);
    }
  }

  static void _put(TextEditingController field, String text) {
    if (field.text != text) {
      field.text = text;
    }
  }

  void dispose() {
    if (!model.isDisposed) {
      model.removeListener(_sync);
    }
    _nameTimer?.cancel();
    _mapTimer?.cancel();
    name.dispose();
    map.dispose();
    _players?.dispose();
  }
}
