/// The pins of the shipped client files (`data/gamedownloader`): what is started and every archive of a
/// direct host carries its SHA-256 (08 G29a).
library;

import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// (file: item, the item) of every shipped client file for [os].
List<(String, ClientItem)> _items(String os) => [
      for (final f in Directory('../../data/gamedownloader').listSync().whereType<File>().where((f) => f.path.endsWith('.yml')))
        for (final m in parseManifests(f.readAsStringSync(), f.uri.pathSegments.last, os))
          for (final it in m.items.where((i) => !i.manual)) ('${f.uri.pathSegments.last}: ${it.name}', it),
    ];

String _pin(ClientItem it) => directParts(it.spec)?.$2 ?? (it.spec.contains('#') ? it.spec.split('#').last : '');

void main() {
  test('16 X62 audit S-53: every installer a client file starts is pinned by SHA-256 (the held file is read again against it)', () {
    final weak = [
      for (final (name, it) in _items('windows'))
        if (it.installer && it.spec.startsWith('url:') && _pin(it).length != 64) name
    ];
    expect(weak, isEmpty);
  });

  test('08 G29a audit S-53: a client archive from a direct host is pinned by SHA-256, not by MD5 alone', () {
    final weak = <String>{
      for (final os in const ['windows', 'linux'])
        for (final (name, it) in _items(os))
          if (it.spec.startsWith('url:') && _pin(it).length != 64) name
    };
    expect(weak, isEmpty, reason: 'MD5 is no pin against a file made to match (08 G29 takes it only where nothing else is published)');
  });
}
