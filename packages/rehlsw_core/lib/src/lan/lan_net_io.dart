/// The LAN of this computer with dart:io: own IPv4 addresses, ping through the ICMP API on Windows or the system program
/// elsewhere (in a helper isolate, 09 N51b), a broadcast socket.
library;

import '../common/system_tool_io.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../common/ip.dart' show parseIPv4;
import '../query/io_network.dart';
import '../query/transport.dart';
import 'lan_netmask.dart';
import 'lan_search.dart';
import 'lan_text.dart' show lanAdapterSkipped;

class IoLanSearchNet implements LanSearchNet {
  IoLanSearchNet(this.net, {this.maxPings = 32, this.includeVpn = true});
  final IoNetwork net;
  bool includeVpn;

  /// System ping programs running at once (the search asks 512; the rest wait).
  final int maxPings;
  List<(String, String)> _nets = const [];
  Future<_PingWorker>? _worker;
  int _pending = 0;
  Timer? _idle;

  /// Reads the own addresses and their masks (Windows: GetIpAddrTable, Linux: /proc/net/route); /24 only where no mask is known.
  Future<void> refresh() async {
    var own = <String>[];
    try {
      final l = await NetworkInterface.list(type: InternetAddressType.IPv4);
      // virtual adapters (Hyper-V, WSL, Docker, VPN) get no sweep and no subnet broadcast: their /20 nets made a search
      // take 49 s; 255.255.255.255 still goes out
      own = [
        for (final i in l)
          if (!lanAdapterSkipped(i.name, includeVpn: includeVpn))
            for (final a in i.addresses)
              if (!a.isLoopback && !a.isLinkLocal) a.address,
      ];
    } on SocketException {
      own = [];
    }
    var masks = const <(String, String)>[];
    try {
      if (Platform.isWindows) {
        masks = parseIpAddrTable(_winTable() ?? Uint8List(0));
      } else if (Platform.isLinux) {
        final f = File('/proc/net/route');
        if (f.existsSync()) masks = masksFromProcRoute(f.readAsStringSync(), own);
      }
    } on Object {
      masks = const [];
    }
    _nets = [
      for (final ip in own) (ip, masks.where((m) => m.$1 == ip).map((m) => m.$2).firstOrNull ?? '255.255.255.0'),
    ];
  }

  /// The MIB_IPADDRTABLE bytes of GetIpAddrTable (iphlpapi, Windows XP and newer), at most 64 KB.
  static Uint8List? _winTable() {
    final lib = DynamicLibrary.open('iphlpapi.dll');
    final get = lib.lookupFunction<Uint32 Function(Pointer<Uint8>, Pointer<Uint32>, Int32), int Function(Pointer<Uint8>, Pointer<Uint32>, int)>('GetIpAddrTable');
    final k = DynamicLibrary.open('kernel32.dll');
    final heap = k.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('GetProcessHeap')();
    if (heap.address == 0) return null;
    final alloc = k.lookupFunction<Pointer<Void> Function(Pointer<Void>, Uint32, IntPtr), Pointer<Void> Function(Pointer<Void>, int, int)>('HeapAlloc');
    final free = k.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Void>), int Function(Pointer<Void>, int, Pointer<Void>)>('HeapFree');
    const cap = 65536;
    final buf = alloc(heap, 8, cap).cast<Uint8>();
    final size = alloc(heap, 8, 4).cast<Uint32>();
    if (buf.address == 0 || size.address == 0) {
      if (buf.address != 0) free(heap, 0, buf.cast());
      if (size.address != 0) free(heap, 0, size.cast());
      return null;
    }
    try {
      size.value = cap;
      if (get(buf, size, 0) != 0) return null;
      return Uint8List.fromList(buf.asTypedList(size.value < cap ? size.value : cap));
    } finally {
      free(heap, 0, buf.cast());
      free(heap, 0, size.cast());
    }
  }

  @override
  List<(String, String)> networks() => _nets;

  /// N51b: the ping programs start in a helper isolate (started here, 32 at a time stalled the search up to 115 ms).
  @override
  Future<bool> ping(String ip, int timeoutMs) async {
    if (InternetAddress.tryParse(ip)?.type != InternetAddressType.IPv4) return false;
    _idle?.cancel();
    _pending++;
    try {
      var w = await (_worker ??= _PingWorker.start(maxPings, _countIcmp));
      if (w.dead) {
        _worker = null;
        w = await (_worker ??= _PingWorker.start(maxPings, _countIcmp));
      }
      return await w.ping(ip, timeoutMs.clamp(1, 10000));
    } on Object {
      _worker = null;
      return false;
    } finally {
      _pending--;
      // an idle helper ends after 10 s, so a tool without close() still ends
      if (_pending == 0) _idle = Timer(const Duration(seconds: 10), close);
    }
  }

  /// Answers asked through the ICMP API so far (Windows; 0 where the ping program asks).
  int viaIcmp = 0;
  void _countIcmp() => viaIcmp++;

  /// Ends the ping isolate; a later ping starts a new one.
  void close() {
    _idle?.cancel();
    _idle = null;
    final w = _worker;
    _worker = null;
    unawaited(w?.then((x) => x.close()).catchError((Object _) {}));
  }

  @override
  Future<BulkUdp?> broadcastUdp() => net.broadcastUdp();
}

/// The helper isolate of the pings: asks [ping] there, answers here.
class _PingWorker {
  _PingWorker._(this._rx, this._icmp);
  final ReceivePort _rx;
  final void Function() _icmp;
  late final SendPort _to;
  final Map<int, Completer<bool>> _wait = {};
  int _id = 0;
  bool dead = false;


  static Future<_PingWorker> start(int parallel, void Function() icmp) async {
    final w = _PingWorker._(ReceivePort(), icmp);
    final ready = Completer<SendPort>();
    w._rx.listen((m) {
      if (m is SendPort) {
        if (!ready.isCompleted) ready.complete(m);
      } else if (m is List && m.length == 3 && m[0] is int && m[1] is bool) {
        if (m[2] == true) w._icmp();
        w._wait.remove(m[0])?.complete(m[1] as bool);
      } else if (m == null) {
        // the helper ended: nothing more comes
        w._end();
      }
    });
    try {
      await Isolate.spawn(_pingMain, [w._rx.sendPort, parallel], onExit: w._rx.sendPort, debugName: 'lan-ping');
    } on Object {
      w._end();
      rethrow;
    }
    w._to = await ready.future;
    return w;
  }

  Future<bool> ping(String ip, int timeoutMs) {
    if (dead) return Future.value(false);
    final id = _id++;
    final c = Completer<bool>();
    _wait[id] = c;
    _to.send([id, ip, timeoutMs]);
    return c.future;
  }

  void _end() {
    dead = true;
    for (final c in _wait.values) {
      c.complete(false);
    }
    _wait.clear();
    _rx.close();
  }

  void close() {
    if (dead) return;
    _to.send('close');
    _end();
  }
}

/// The helper isolate: at most [parallel] pings at once, the rest wait in order. Windows asks through the ICMP API
/// (09 N51b: no program per ping); without it, and elsewhere, the ping program.
Future<void> _pingMain(List<Object?> a) async {
  final back = a[0]! as SendPort;
  final parallel = a[1]! as int;
  final rx = ReceivePort();
  back.send(rx.sendPort);
  final icmp = Platform.isWindows ? _Icmp.open() : null;
  final queue = Queue<List<Object?>>();
  var running = 0;
  late final void Function() pump;
  void done(List<Object?> m, bool ok, bool viaIcmp) {
    running--;
    back.send([m[0], ok, viaIcmp]);
    pump();
  }

  pump = () {
    while (running < parallel && queue.isNotEmpty) {
      final m = queue.removeFirst();
      running++;
      if (icmp != null && icmp.start(m[1]! as String, m[2]! as int, (ok) => done(m, ok, true))) {
        continue;
      }
      unawaited(_pingOnce(m[1]! as String, m[2]! as int).then((ok) => done(m, ok, false)));
    }
  };

  rx.listen((m) {
    if (m == 'close') {
      queue.clear();
      icmp?.close();
      rx.close();
    } else if (m is List && m.length == 3 && m[0] is int && m[1] is String && m[2] is int) {
      queue.add(m);
      pump();
    }
  });
}

Future<bool> _pingOnce(String ip, int timeoutMs) async {
  try {
    final r = Platform.isWindows
        ? await Process.run(windowsTool('PING.EXE'), ['-n', '1', '-w', '$timeoutMs', ip])
        : Platform.isMacOS
            ? await Process.run('ping', ['-c', '1', '-W', '$timeoutMs', ip])
            : await Process.run('ping', ['-c', '1', '-W', '${(timeoutMs / 1000).ceil()}', ip]);
    return r.exitCode == 0 && (!Platform.isWindows || '${r.stdout}'.contains('TTL='));
  } on Object {
    return false;
  }
}

typedef _SendC =
    Uint32 Function(IntPtr, IntPtr, Pointer<Void>, Pointer<Void>, Uint32, Pointer<Void>, Uint16, Pointer<Void>, Pointer<Void>, Uint32, Uint32);
typedef _SendD = int Function(int, int, Pointer<Void>, Pointer<Void>, int, Pointer<Void>, int, Pointer<Void>, Pointer<Void>, int, int);

/// One echo in flight: its event, reply buffer, address (network order) and when it is given up.
final class _Echo {
  _Echo(this.event, this.buf, this.addr, this.deadline, this.done);
  final int event;
  final Pointer<Uint8> buf;
  final int addr, deadline;
  final void Function(bool ok) done;
}

/// ICMP echo through iphlpapi (Windows XP and newer, no admin rights): IcmpSendEcho2 with an event per echo, the events
/// looked at every 10 ms on this isolate. Bounded by the caller's parallel count; falls back after [_maxLeaked] unsignalled replies.
final class _Icmp {
  _Icmp._(
    this._h,
    this._data,
    this._send,
    this._parse,
    this._closeIcmp,
    this._event,
    this._wait,
    this._closeHandle,
    this._lastError,
    this._alloc,
    this._free,
    this._heap,
  );

  /// ICMP_ECHO_REPLY (40) + 32 data + 8 + IO_STATUS_BLOCK (16), with room.
  static const int _replySize = 256;
  static const int _dataSize = 32;
  static const int _errorIoPending = 997;

  /// Bound on unsignalled reply buffers kept so a broken driver cannot grow native heap without limit (64 KiB max).
  static const int _maxLeaked = 256;

  final int _h;
  final Pointer<Uint8> _data;
  final _SendD _send;
  final int Function(Pointer<Void>, int) _parse;
  final int Function(int) _closeIcmp;
  final int Function(Pointer<Void>, int, int, Pointer<Void>) _event;
  final int Function(int, int) _wait;
  final int Function(int) _closeHandle;
  final int Function() _lastError;
  final Pointer<Void> Function(Pointer<Void>, int, int) _alloc;
  final int Function(Pointer<Void>, int, Pointer<Void>) _free;
  final Pointer<Void> _heap;
  final List<_Echo> _live = [];
  final Stopwatch _clock = Stopwatch()..start();
  Timer? _tick;
  bool _closed = false;
  int _leaked = 0;

  static _Icmp? open() {
    try {
      final ip = DynamicLibrary.open('iphlpapi.dll');
      final k = DynamicLibrary.open('kernel32.dll');
      // Look up every symbol before acquiring any OS handle so a missing export never leaks a handle.
      final createIcmp = ip.lookupFunction<IntPtr Function(), int Function()>('IcmpCreateFile');
      final send = ip.lookupFunction<_SendC, _SendD>('IcmpSendEcho2', isLeaf: true);
      final parse = ip.lookupFunction<Uint32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('IcmpParseReplies');
      final closeIcmp = ip.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IcmpCloseHandle');
      final event = k.lookupFunction<IntPtr Function(Pointer<Void>, Int32, Int32, Pointer<Void>), int Function(Pointer<Void>, int, int, Pointer<Void>)>('CreateEventW');
      final wait = k.lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>('WaitForSingleObject', isLeaf: true);
      final closeHandle = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
      final lastError = k.lookupFunction<Uint32 Function(), int Function()>('GetLastError', isLeaf: true);
      final alloc = k.lookupFunction<Pointer<Void> Function(Pointer<Void>, Uint32, IntPtr), Pointer<Void> Function(Pointer<Void>, int, int)>('HeapAlloc');
      final free = k.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Void>), int Function(Pointer<Void>, int, Pointer<Void>)>('HeapFree');
      final heap = k.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('GetProcessHeap')();
      if (heap.address == 0) return null;
      final data = alloc(heap, 8, _dataSize).cast<Uint8>();
      if (data.address == 0) return null;
      for (var i = 0; i < _dataSize; i++) {
        data[i] = 0x61 + i % 23; // abcdefghijklmnopqrstuvwabcdefghi, as Windows ping sends
      }
      final h = createIcmp();
      if (h == -1 || h == 0) {
        free(heap, 0, data.cast());
        return null;
      }
      // Warm up the leaf FFI stubs before the first send so JIT compilation never clobbers Win32 LastError.
      lastError();
      return _Icmp._(h, data, send, parse, closeIcmp, event, wait, closeHandle, lastError, alloc, free, heap);
    } on Object {
      return null;
    }
  }

  /// Sends one echo to [ip] (IPv4 text); [done] gets the answer. False when it could not be sent (the caller falls back).
  bool start(String ip, int timeoutMs, void Function(bool ok) done) {
    if (_closed || _leaked >= _maxLeaked) return false;
    final b = parseIPv4(ip);
    if (b == null) return false;
    final waitMs = timeoutMs.clamp(1, 10000);
    final addr = b[0] | b[1] << 8 | b[2] << 16 | b[3] << 24;
    final ev = _event(nullptr, 1, 0, nullptr);
    if (ev == 0) return false;
    final buf = _alloc(_heap, 8, _replySize).cast<Uint8>();
    if (buf.address == 0) {
      _closeHandle(ev);
      return false;
    }
    final ret = _send(_h, ev, nullptr, nullptr, addr, _data.cast(), _dataSize, nullptr, buf.cast(), _replySize, waitMs);
    final err = _lastError();
    if (ret > 0 || _wait(ev, 0) == 0) {
      // Completed immediately (synchronous or event already signalled).
      final r = buf.cast<Uint32>();
      final ok = (ret > 0 || _parse(buf.cast(), _replySize) > 0) && r[1] == 0 && r[0] == addr;
      _closeHandle(ev);
      _free(_heap, 0, buf.cast());
      scheduleMicrotask(() => done(ok));
      return true;
    }
    if (err != 0 && err != _errorIoPending) {
      // Immediate send error: no async I/O was queued, so the event will never signal and the buffer is safe to free now.
      _closeHandle(ev);
      _free(_heap, 0, buf.cast());
      scheduleMicrotask(() => done(false));
      return true;
    }
    _live.add(_Echo(ev, buf, addr, _clock.elapsedMilliseconds + waitMs + 1000, done));
    _tick ??= Timer.periodic(const Duration(milliseconds: 10), (_) => _poll());
    return true;
  }

  void _poll() {
    final now = _clock.elapsedMilliseconds;
    final finished = <(_Echo, bool)>[];
    _live.removeWhere((e) {
      if (_wait(e.event, 0) == 0) {
        // WAIT_OBJECT_0: the reply buffer is complete; an answer counts from the address asked with status success
        final r = e.buf.cast<Uint32>();
        final ok = _parse(e.buf.cast(), _replySize) > 0 && r[1] == 0 && r[0] == e.addr;
        _closeHandle(e.event);
        _free(_heap, 0, e.buf.cast());
        finished.add((e, ok));
        return true;
      }
      if (now > e.deadline) {
        // never signalled: the buffer is kept (the system may still write it), counted toward the cap, the event goes
        _leaked++;
        _closeHandle(e.event);
        finished.add((e, false));
        return true;
      }
      return false;
    });
    if (_live.isEmpty) {
      _tick?.cancel();
      _tick = null;
    }
    for (final (e, ok) in finished) {
      e.done(ok);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _tick?.cancel();
    _tick = null;
    final left = List<_Echo>.of(_live);
    _live.clear();
    // Close the ICMP handle first so Windows cancels pending async echoes on it before we inspect their events.
    _closeIcmp(_h);
    for (final e in left) {
      if (_wait(e.event, 0) == 0) {
        _free(_heap, 0, e.buf.cast());
      } else {
        _leaked++;
      }
      _closeHandle(e.event);
      e.done(false);
    }
    // Safe to free the shared request payload only when no unsignalled echo may still reference it.
    if (_leaked == 0 && _data.address != 0) {
      _free(_heap, 0, _data.cast());
    }
  }
}

/// Win32 IP_STATUS codes returned by IcmpSendEcho.
const int icmpStatusSuccess = 0;
const int icmpStatusReqTimedOut = 11010;
const int icmpStatusTtlExpiredTransit = 11013;
const int icmpStatusTtlExpiredReassem = 11014;

/// Win32 IP_OPTION_INFORMATION structure with native 32-bit/64-bit alignment.
final class IpOptionInformation extends Struct {
  @Uint8()
  external int ttl;

  @Uint8()
  external int tos;

  @Uint8()
  external int flags;

  @Uint8()
  external int optionsSize;

  external Pointer<Uint8> optionsData;
}

/// Result of a single ICMP echo probe with an explicit TTL.
class IcmpProbeResult {
  const IcmpProbeResult({
    required this.ttl,
    required this.status,
    this.responderIp,
    this.rttMs,
    this.reachedTarget = false,
  });

  final int ttl;
  final int status;
  final String? responderIp;
  final int? rttMs;
  final bool reachedTarget;

  bool get responded =>
      responderIp != null && (status == icmpStatusSuccess || status == icmpStatusTtlExpiredTransit);
}

typedef _IcmpSendEchoC = Uint32 Function(
  IntPtr,
  Uint32,
  Pointer<Void>,
  Uint16,
  Pointer<IpOptionInformation>,
  Pointer<Void>,
  Uint32,
  Uint32,
);
typedef _IcmpSendEchoD = int Function(
  int,
  int,
  Pointer<Void>,
  int,
  Pointer<IpOptionInformation>,
  Pointer<Void>,
  int,
  int,
);

String _ipv4FromU32(int addr) =>
    '${addr & 0xFF}.${(addr >> 8) & 0xFF}.${(addr >> 16) & 0xFF}.${(addr >> 24) & 0xFF}';

/// Synchronous Windows ICMP echo probe with custom [ttl] via iphlpapi.dll IcmpSendEcho (no admin rights needed).
IcmpProbeResult winIcmpProbeSync(String ip, {int ttl = 128, int timeoutMs = 1000}) {
  final clampedTtl = ttl.clamp(1, 255);
  if (!Platform.isWindows) {
    return IcmpProbeResult(ttl: clampedTtl, status: icmpStatusReqTimedOut);
  }
  final b = parseIPv4(ip);
  if (b == null) {
    return IcmpProbeResult(ttl: clampedTtl, status: icmpStatusReqTimedOut);
  }
  final waitMs = timeoutMs.clamp(1, 15000);
  final addr = b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24);
  const dataSize = 32;
  const replySize = 256;
  try {
    final ipLib = DynamicLibrary.open('iphlpapi.dll');
    final kLib = DynamicLibrary.open('kernel32.dll');
    final createIcmp = ipLib.lookupFunction<IntPtr Function(), int Function()>('IcmpCreateFile');
    final sendEcho = ipLib.lookupFunction<_IcmpSendEchoC, _IcmpSendEchoD>('IcmpSendEcho');
    final closeIcmp = ipLib.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IcmpCloseHandle');
    final lastError = kLib.lookupFunction<Uint32 Function(), int Function()>('GetLastError', isLeaf: true);
    final alloc = kLib.lookupFunction<Pointer<Void> Function(Pointer<Void>, Uint32, IntPtr),
        Pointer<Void> Function(Pointer<Void>, int, int)>('HeapAlloc');
    final free = kLib.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Void>),
        int Function(Pointer<Void>, int, Pointer<Void>)>('HeapFree');
    final heap = kLib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('GetProcessHeap')();
    if (heap.address == 0) {
      return IcmpProbeResult(ttl: clampedTtl, status: icmpStatusReqTimedOut);
    }

    final handle = createIcmp();
    if (handle == 0 || handle == -1) {
      return IcmpProbeResult(ttl: clampedTtl, status: icmpStatusReqTimedOut);
    }

    final reqData = alloc(heap, 8, dataSize).cast<Uint8>();
    final opts = alloc(heap, 8, sizeOf<IpOptionInformation>()).cast<IpOptionInformation>();
    final replyBuf = alloc(heap, 8, replySize).cast<Uint8>();
    try {
      if (reqData.address == 0 || opts.address == 0 || replyBuf.address == 0) {
        return IcmpProbeResult(ttl: clampedTtl, status: icmpStatusReqTimedOut);
      }
      for (var i = 0; i < dataSize; i++) {
        reqData[i] = 0x61 + (i % 23);
      }
      opts.ref
        ..ttl = clampedTtl
        ..tos = 0
        ..flags = 0
        ..optionsSize = 0
        ..optionsData = nullptr;

      // Warm up leaf GetLastError stub before IcmpSendEcho.
      lastError();
      final ret = sendEcho(handle, addr, reqData.cast(), dataSize, opts, replyBuf.cast(), replySize, waitMs);
      final err = lastError();
      final r = replyBuf.cast<Uint32>();
      final replyAddr = r[0];
      final replyStatus = r[1];
      final replyRtt = r[2];

      if (ret > 0) {
        final ipStr = replyAddr != 0 ? _ipv4FromU32(replyAddr) : null;
        final reached = replyStatus == icmpStatusSuccess;
        return IcmpProbeResult(
          ttl: clampedTtl,
          status: replyStatus,
          responderIp: ipStr,
          rttMs: ipStr != null ? replyRtt : null,
          reachedTarget: reached,
        );
      }
      final st = replyStatus != 0 ? replyStatus : err;
      if (replyAddr != 0 && (st == icmpStatusTtlExpiredTransit || st == icmpStatusSuccess)) {
        return IcmpProbeResult(
          ttl: clampedTtl,
          status: st,
          responderIp: _ipv4FromU32(replyAddr),
          rttMs: replyRtt,
          reachedTarget: st == icmpStatusSuccess,
        );
      }
      return IcmpProbeResult(
        ttl: clampedTtl,
        status: st == 0 ? icmpStatusReqTimedOut : st,
      );
    } finally {
      if (reqData.address != 0) free(heap, 0, reqData.cast());
      if (opts.address != 0) free(heap, 0, opts.cast());
      if (replyBuf.address != 0) free(heap, 0, replyBuf.cast());
      closeIcmp(handle);
    }
  } on Object {
    return IcmpProbeResult(ttl: clampedTtl, status: icmpStatusReqTimedOut);
  }
}

/// Non-blocking Windows ICMP echo probe with custom [ttl], executed in a background isolate.
Future<IcmpProbeResult> winIcmpProbe(String ip, {int ttl = 128, int timeoutMs = 1000}) =>
    Isolate.run(() => winIcmpProbeSync(ip, ttl: ttl, timeoutMs: timeoutMs));

