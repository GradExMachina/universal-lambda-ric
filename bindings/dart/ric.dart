import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

final _lib = DynamicLibrary.open(
    Platform.environment['RIC_LIBRARY'] ?? 'dist/libfadews_ric_ffi.so');
final _init = _lib.lookupFunction<
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>),
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>)>("ric_init");
final _acquire = _lib.lookupFunction<Pointer<Void> Function(Pointer<Void>),
    Pointer<Void> Function(Pointer<Void>)>("ric_acquire");
final _free = _lib.lookupFunction<Void Function(Pointer<Void>),
    void Function(Pointer<Void>)>("ric_free");
final _release = _lib.lookupFunction<
    Void Function(Pointer<Void>, Pointer<Void>, Uint8),
    void Function(Pointer<Void>, Pointer<Void>, int)>("ric_release");
final _poll = _lib.lookupFunction<Int32 Function(Pointer<Void>),
    int Function(Pointer<Void>)>("ric_poll");
final _view = _lib.lookupFunction<
    Pointer<Uint8> Function(Pointer<Void>, Int32, Pointer<UintPtr>),
    Pointer<Uint8> Function(Pointer<Void>, int, Pointer<UintPtr>)>("ric_view");
final _post = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Uint8>, UintPtr,
        Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>),
    int Function(
        Pointer<Void>,
        Pointer<Utf8>,
        Pointer<Uint8>,
        int,
        Pointer<Utf8>,
        Pointer<Utf8>,
        Pointer<Utf8>,
        Pointer<Utf8>)>("ric_post");
final _restore_next = _lib.lookupFunction<Int32 Function(Pointer<Void>),
    int Function(Pointer<Void>)>("ric_restore_next");
final _lifecycle_error = _lib.lookupFunction<
    Int32 Function(
        Pointer<Void>, Uint8, Pointer<Utf8>, Pointer<Uint8>, UintPtr),
    int Function(Pointer<Void>, int, Pointer<Utf8>, Pointer<Uint8>,
        int)>("ric_lifecycle_error");
final _stream_open = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>,
        Pointer<Pointer<Void>>),
    int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>,
        Pointer<Pointer<Void>>)>("ric_stream_open");
final _stream_write = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Uint8>, UintPtr),
    int Function(Pointer<Void>, Pointer<Uint8>, int)>("ric_stream_write");
final _stream_finish = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Uint8>, UintPtr),
    int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Uint8>,
        int)>("ric_stream_finish");
final _stream_abort = _lib.lookupFunction<Void Function(Pointer<Void>),
    void Function(Pointer<Void>)>("ric_stream_abort");

Pointer<Utf8> _text(Arena a, String? s) {
  if (s == null) return nullptr;
  if (s.contains('\x00')) throw ArgumentError("NUL in text");
  return s.toNativeUtf8(allocator: a);
}

Pointer<Uint8> _data(Arena a, List<int> b) {
  if (b.isEmpty) return nullptr;
  final p = a<Uint8>(b.length);
  p.asTypedList(b.length).setAll(0, b);
  return p;
}

void _check(int code) {
  if (code != 0) throw StateError("Runtime API error $code");
}

class Event {
  final Uint8List body;
  final List<String> fields;
  String get id => fields[1];
  String get type => fields[7];
  String get attempt => fields[8];
  Event(this.body, this.fields);
}

class Client {
  Pointer<Void> _handle = nullptr;
  Pointer<Void> get _p {
    if (_handle == nullptr) throw StateError("closed session");
    return _handle;
  }

  Client(String addr) {
    using((a) {
      final pool = _init(_text(a, addr), _text(a, "dart"));
      if (pool == nullptr) throw ArgumentError("invalid endpoint");
      _handle = _acquire(pool);
      _free(pool);
    });
  }
  void close() {
    if (_handle != nullptr) _release(nullptr, _handle, 0);
    _handle = nullptr;
  }

  Event poll() => using((a) {
        _check(_poll(_p));
        final size = a<UintPtr>();
        Uint8List view(int i) {
          final p = _view(_p, i, size);
          return size.value == 0 ? Uint8List(0) : p.asTypedList(size.value);
        }

        return Event(Uint8List.fromList(view(-1)),
            List.generate(9, (i) => utf8.decode(view(i))));
      });
  void post(Event e, List<int> body,
      {String type = "application/json", String? kind, String trace = ""}) {
    using((a) => _check(_post(
        _p,
        _text(a, e.id),
        _data(a, body),
        body.length,
        _text(a, type),
        _text(a, e.attempt),
        _text(a, kind == null ? null : trace),
        _text(a, kind))));
  }

  void lifecycle(bool restore, String kind, String body) {
    final b = utf8.encode(body);
    using((a) => _check(_lifecycle_error(
        _p, restore ? 1 : 0, _text(a, kind), _data(a, b), b.length)));
  }

  void restore() => _check(_restore_next(_p));
  Future<void> snapstart(Future<void> Function() before,
      Future<void> Function(Uint8List) after) async {
    if (Platform.environment["AWS_LAMBDA_INITIALIZATION_TYPE"] != "snap-start")
      return;
    try {
      await before();
    } catch (_) {
      lifecycle(false, "Runtime.BeforeSnapshotError",
          '{"errorMessage":"Before snapshot failed"}');
      rethrow;
    }
    restore();
    try {
      final f = File("/dev/urandom").openSync();
      late Uint8List seed;
      try {
        seed = f.readSync(32);
      } finally {
        f.closeSync();
      }
      if (seed.length != 32) throw StateError("entropy read");
      await after(seed);
    } catch (_) {
      lifecycle(true, "Runtime.AfterRestoreError",
          '{"errorMessage":"After restore failed"}');
      rethrow;
    }
  }

  ResponseStream stream(Event e, String type) => using((a) {
        final out = a<Pointer<Void>>();
        _check(_stream_open(
            _p, _text(a, e.id), _text(a, type), _text(a, e.attempt), out));
        return ResponseStream._(out.value);
      });
}

class ResponseStream {
  Pointer<Void> _p;
  ResponseStream._(this._p);
  void abort() {
    if (_p != nullptr) _stream_abort(_p);
    _p = nullptr;
  }

  void write(List<int> b) {
    if (_p == nullptr) throw StateError("closed stream");
    using((a) => _check(_stream_write(_p, _data(a, b), b.length)));
  }

  void finish([String? kind, String body = ""]) {
    if (_p == nullptr) throw StateError("closed stream");
    final b = utf8.encode(body);
    using((a) {
      final code = _stream_finish(_p, _text(a, kind), _data(a, b), b.length);
      _p = nullptr;
      _check(code);
    });
  }
}
