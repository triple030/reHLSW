/// A bounded bzip2 decoder for compressed A2S answers (02-queries rule 27a): foreign data, every count checked,
/// the output never beyond [maxOut]; anything wrong is a [PacketError].
library;

import 'dart:typed_data';

import 'bytes.dart';

class _Bits {
  _Bits(this.b);
  final List<int> b;
  int pos = 0, _buf = 0, _n = 0;

  int bits(int n) {
    while (_n < n) {
      if (pos >= b.length) throw const PacketError('bzip2 end');
      _buf = ((_buf << 8) | b[pos++]) & 0xFFFFFFFF;
      _n += 8;
    }
    _n -= n;
    return (_buf >> _n) & ((1 << n) - 1);
  }

  int bit() => bits(1);
}

/// The bytes of a bzip2 stream; at most [maxOut] bytes out, at most [maxBlocks] blocks, and at most [maxSteps] decode steps.
Uint8List bunzip2(List<int> data, {int maxOut = 262144, int maxBlocks = 8, int? maxSteps}) {
  if (data.length < 14 || data[0] != 0x42 || data[1] != 0x5A || data[2] != 0x68) throw const PacketError('bzip2 magic');
  final level = data[3] - 0x30;
  if (level < 1 || level > 9) throw const PacketError('bzip2 level');
  // a block byte gives at least 4/5 of an output byte (four equal bytes and a zero count): no block beyond that
  final blockMax = level * 100000 < maxOut * 5 ~/ 4 + 8 ? level * 100000 : maxOut * 5 ~/ 4 + 8;
  final stepBudget = maxSteps ?? (maxOut * 8 + 200000);
  var steps = 0;
  void step() {
    if (++steps > stepBudget) throw const PacketError('bzip2 step limit');
  }

  final r = _Bits(data)..pos = 4;
  final out = BytesBuilder(copy: false);
  var total = 0;
  for (var block = 0;; block++) {
    final m1 = r.bits(24), m2 = r.bits(24);
    if (m1 == 0x177245 && m2 == 0x385090) break;
    if (m1 != 0x314159 || m2 != 0x265359) throw const PacketError('bzip2 block magic');
    if (block >= maxBlocks) throw const PacketError('bzip2 blocks');
    r.bits(32); // block CRC: the caller checks the whole answer
    if (r.bit() != 0) throw const PacketError('bzip2 randomised');
    final orig = r.bits(24);
    // symbols in use
    final used = r.bits(16);
    final seqToUnseq = <int>[];
    for (var i = 0; i < 16; i++) {
      if (used & (0x8000 >> i) == 0) continue;
      final w = r.bits(16);
      for (var j = 0; j < 16; j++) {
        if (w & (0x8000 >> j) != 0) seqToUnseq.add(i * 16 + j);
      }
    }
    if (seqToUnseq.isEmpty) throw const PacketError('bzip2 no symbols');
    final alpha = seqToUnseq.length + 2;
    final nGroups = r.bits(3);
    if (nGroups < 2 || nGroups > 6) throw const PacketError('bzip2 groups');
    final nSel = r.bits(15);
    if (nSel < 1 || nSel > 18002) throw const PacketError('bzip2 selectors');
    final mtfSel = List<int>.generate(nGroups, (i) => i);
    final sel = Uint8List(nSel);
    for (var i = 0; i < nSel; i++) {
      step();
      var j = 0;
      while (r.bit() == 1) {
        if (++j >= nGroups) throw const PacketError('bzip2 selector');
      }
      final v = mtfSel.removeAt(j);
      mtfSel.insert(0, v);
      sel[i] = v;
    }
    // code lengths and decode tables per group
    final limit = List.generate(nGroups, (_) => Int32List(21)), base = List.generate(nGroups, (_) => Int32List(21));
    final perm = List.generate(nGroups, (_) => Int32List(alpha));
    final minLen = Int32List(nGroups);
    for (var g = 0; g < nGroups; g++) {
      final len = Uint8List(alpha);
      var c = r.bits(5);
      for (var s = 0; s < alpha; s++) {
        while (true) {
          step();
          if (c < 1 || c > 20) throw const PacketError('bzip2 code length');
          if (r.bit() == 0) break;
          c += r.bit() == 0 ? 1 : -1;
        }
        len[s] = c;
      }
      var lo = 32, hi = 0;
      for (final l in len) {
        if (l < lo) lo = l;
        if (l > hi) hi = l;
      }
      var p = 0;
      for (var l = lo; l <= hi; l++) {
        for (var s = 0; s < alpha; s++) {
          if (len[s] == l) perm[g][p++] = s;
        }
      }
      final count = Int32List(22);
      for (final l in len) {
        count[l]++;
      }
      var code = 0, idx = 0;
      for (var l = lo; l <= hi; l++) {
        base[g][l] = idx - code;
        code += count[l];
        idx += count[l];
        limit[g][l] = code - 1;
        code <<= 1;
      }
      for (var l = hi + 1; l <= 20; l++) {
        limit[g][l] = -1;
      }
      for (var l = 1; l < lo; l++) {
        limit[g][l] = -1;
      }
      minLen[g] = lo;
    }
    // the MTF / run length symbols to the block's bytes
    final tt = Int32List(blockMax);
    final counts = Int32List(256);
    final mtf = Uint8List.fromList(List<int>.generate(256, (i) => i));
    var n = 0, runPos = 0, run = 0, groupLeft = 0, selIdx = 0, g = 0;
    final eob = alpha - 1;
    while (true) {
      step();
      if (groupLeft == 0) {
        if (selIdx >= nSel) throw const PacketError('bzip2 selector end');
        g = sel[selIdx++];
        groupLeft = 50;
      }
      groupLeft--;
      var l = minLen[g];
      var v = r.bits(l);
      while (l <= 20 && v > limit[g][l]) {
        l++;
        if (l > 20) throw const PacketError('bzip2 code');
        v = (v << 1) | r.bit();
      }
      final i = v + base[g][l];
      if (i < 0 || i >= alpha) throw const PacketError('bzip2 symbol');
      final sym = perm[g][i];
      if (sym <= 1) {
        // RUNA / RUNB: a run of the front symbol
        if (runPos > 20) throw const PacketError('bzip2 run');
        run += (sym + 1) << runPos;
        runPos++;
        continue;
      }
      if (runPos > 0) {
        final b = seqToUnseq[mtf[0]];
        if (n + run > blockMax) throw const PacketError('bzip2 block size');
        counts[b] += run;
        for (var k = 0; k < run; k++) {
          tt[n++] = b;
        }
        run = 0;
        runPos = 0;
      }
      if (sym == eob) break;
      final k = sym - 1;
      if (k >= seqToUnseq.length) throw const PacketError('bzip2 mtf');
      final x = mtf[k];
      mtf.setRange(1, k + 1, mtf);
      mtf[0] = x;
      if (n >= blockMax) throw const PacketError('bzip2 block size');
      final b = seqToUnseq[x];
      counts[b]++;
      tt[n++] = b;
    }
    if (orig >= n) throw const PacketError('bzip2 origin');
    // inverse BWT
    final cf = Int32List(256);
    var sum = 0;
    for (var c = 0; c < 256; c++) {
      cf[c] = sum;
      sum += counts[c];
    }
    final next = Int32List(n);
    for (var i = 0; i < n; i++) {
      next[cf[tt[i] & 0xFF]++] = i;
    }
    // the last run length step: four equal bytes and a count
    var p = next[orig];
    var last = -1, same = 0;
    final blk = BytesBuilder(copy: false);
    final chunk = Uint8List(4096);
    var ci = 0;
    void put(int b) {
      if (total >= maxOut) throw const PacketError('bzip2 too big');
      chunk[ci++] = b;
      total++;
      if (ci == chunk.length) {
        blk.add(Uint8List.fromList(chunk));
        ci = 0;
      }
    }

    for (var i = 0; i < n; i++) {
      step();
      final b = tt[p] & 0xFF;
      p = next[p];
      if (same == 4) {
        for (var k = 0; k < b; k++) {
          put(last);
        }
        same = 0;
        last = -1;
        continue;
      }
      if (b == last) {
        same++;
      } else {
        last = b;
        same = 1;
      }
      put(b);
    }
    if (ci > 0) blk.add(Uint8List.sublistView(chunk, 0, ci));
    out.add(blk.takeBytes());
  }
  return out.takeBytes();
}

final Uint32List _crc32Table = () {
  final t = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (c >>> 1) ^ 0xEDB88320 : (c >>> 1);
    }
    t[i] = c;
  }
  return t;
}();

/// CRC-32 (IEEE, reflected) as the A2S compressed answer carries it.
int crc32(List<int> b) {
  var c = 0xFFFFFFFF;
  final t = _crc32Table;
  for (var i = 0; i < b.length; i++) {
    c = t[(c ^ b[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
