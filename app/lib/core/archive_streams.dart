import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show BZip2Codec, XzDecoderConverter;
import 'package:rehlsw_core/io.dart' show ioChunkInflater;
import 'package:rehlsw_core/rehlsw_core.dart' show ChunkInflater, ChunkInflaterFactory, TarCompression;

/// Default streaming tar decoders used by the app (gzip via dart:io, bzip2 and xz via archive).
const Map<TarCompression, ChunkInflaterFactory> appTarDecoders = <TarCompression, ChunkInflaterFactory>{
  TarCompression.gz: ioChunkInflater,
  TarCompression.bz2: bzip2ChunkInflater,
  TarCompression.xz: xzChunkInflater,
};

/// Streaming bzip2 decompressor backed by `package:archive`'s chunked decoder.
ChunkInflater bzip2ChunkInflater() =>
    _ConverterChunkInflater((sink) => const BZip2Codec().decoder.startChunkedConversion(sink));

/// Streaming xz decompressor backed by `package:archive`'s chunked decoder.
ChunkInflater xzChunkInflater() =>
    _ConverterChunkInflater((sink) => const XzDecoderConverter().startChunkedConversion(sink));

class _StopInflate implements Exception {
  const _StopInflate();
}

class _ConverterChunkInflater implements ChunkInflater {
  _ConverterChunkInflater(ByteConversionSink Function(Sink<List<int>> sink) start) {
    _sink = start(_outSink);
  }

  late final ByteConversionSink _sink;
  // Closed by _sink.close() in finish().
  // ignore: close_sinks
  late final _ChunkCallbackSink _outSink = _ChunkCallbackSink(this);
  bool Function(Uint8List part)? _out;
  bool _stopped = false;
  Object? _outError;
  StackTrace? _outStack;

  void _emit(Uint8List chunk) {
    if (_stopped || chunk.isEmpty) {
      return;
    }
    final out = _out;
    if (out == null) {
      return;
    }
    try {
      if (!out(chunk)) {
        _stopped = true;
        throw const _StopInflate();
      }
    } on Object catch (e, st) {
      _outError = e;
      _outStack = st;
      _stopped = true;
      rethrow;
    }
  }

  @override
  bool add(Uint8List packed, bool Function(Uint8List part) out) {
    if (_stopped) {
      return false;
    }
    _out = out;
    try {
      // Feed in 16 KB slices so caps and early tar termination stop decoding promptly.
      for (var at = 0; at < packed.length && !_stopped; at += 16384) {
        final end = at + 16384 < packed.length ? at + 16384 : packed.length;
        _sink.addSlice(packed, at, end, false);
      }
    } on Object {
      if (_outError != null) {
        Error.throwWithStackTrace(_outError!, _outStack!);
      }
      if (_stopped) {
        return false;
      }
      rethrow;
    } finally {
      _out = null;
    }
    return !_stopped;
  }

  @override
  bool finish(bool Function(Uint8List part) out) {
    if (_stopped) {
      return false;
    }
    _out = out;
    try {
      _sink.close();
    } on Object {
      if (_outError != null) {
        Error.throwWithStackTrace(_outError!, _outStack!);
      }
      if (_stopped) {
        return false;
      }
      rethrow;
    } finally {
      _out = null;
    }
    return !_stopped;
  }
}

class _ChunkCallbackSink extends ByteConversionSinkBase {
  _ChunkCallbackSink(this._owner);
  final _ConverterChunkInflater _owner;

  @override
  void add(List<int> chunk) {
    if (chunk.isEmpty) {
      return;
    }
    _owner._emit(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
  }

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    if (end > start) {
      final bytes = chunk is Uint8List
          ? Uint8List.sublistView(chunk, start, end)
          : Uint8List.fromList(chunk.sublist(start, end));
      _owner._emit(bytes);
    }
  }

  @override
  void close() {}
}
