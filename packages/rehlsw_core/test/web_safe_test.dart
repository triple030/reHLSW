// rehlsw_core.dart builds for the web: no dart:io, dart:ffi or dart:isolate behind it and no 64 bit integers.
import 'dart:async';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/plain_failure_stub.dart' as web;
import 'package:rehlsw_core/src/masters/static_feed_web.dart' as web_feed;
import 'package:rehlsw_core/src/net/traceroute_defaults_stub.dart' as web_trace;
import 'package:test/test.dart';

import 'support/web_graph.dart';

void main() {
  final graph = WebGraph.walk('lib/rehlsw_core.dart');

  test('the walk reaches the engine', () {
    expect(graph.files.length, greaterThan(80));
    for (final f in ['server_rows.dart', 'static_feed_web.dart', 'plain_failure_stub.dart', 'rcon_client_modern.dart']) {
      expect(graph.files.any((x) => x.endsWith(f)), isTrue, reason: f);
    }
  });

  test('no dart:io, dart:ffi or dart:isolate on the web', () => expect(graph.forbidden, isEmpty));

  test('no 64 bit lists, shifts or literals', () => expect(graph.hazards(), isEmpty));

  test('both barrels in one file: the shared names are the same ones', () {
    // an ambiguous name would not compile here
    final TraceProber prober = NativeTraceProber();
    expect(prober, isA<CancellableTraceProber>());
    expect(TracerouteSession('192.0.2.1', prober: prober).targetHost, '192.0.2.1');
    expect(plainFailure(const SocketException('')), 'The server could not be reached.');
    expect(boundedGunzip(gzipJsonBytes('{}')), [0x7b, 0x7d]);
  });

  group('the web branches', () {
    test('plain failures', () {
      expect(web.plainFailure(TimeoutException('late')), 'The server did not answer in time.');
      expect(web.plainFailure(StateError('no state')), 'no state');
      expect(web.plainFailure(const FormatException('bad number')), 'bad number');
      expect(web.plainFailure(Exception('')), 'An unexpected error.');
      expect(web.isFileSystemFailure(const FileSystemException('x')), isFalse);
      expect(web.isNetworkUnavailableFailure(TimeoutException('late')), isTrue);
      expect(web.isNetworkUnavailableFailure(StateError('x')), isFalse);
    });

    test('the feed codec: nothing packed, the decode runs in place', () async {
      expect(web_feed.gunzipBounded(gzipJsonBytes('{}'), 100), isNull);
      expect(() => web_feed.gzipBytes([1], 9), throwsUnsupportedError);
      expect(await web_feed.runFeedDecode(() => 7), 7);
      expect(web_feed.transportUnpacksGzip, isTrue);
    });

    test('a traceroute without a prober says so', () async {
      final s = TracerouteSession('192.0.2.1', prober: web_trace.defaultTraceProber(), reverseDns: web_trace.defaultReverseDns);
      final snap = await s.discover();
      expect(snap.hops, isEmpty);
      expect(snap.error, contains('browser'));
      await s.close();
    });
  });
}
