import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

final _library = DynamicLibrary.open('dist/events/libuniversal_ric_events.so');
final _check = _library.lookupFunction<
    Int32 Function(Pointer<Uint8>, UintPtr, Pointer<Uint8>, UintPtr),
    int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)>('ric_event_check');

int checkEvent(String model, Uint8List payload) {
  final name = utf8.encode(model);
  final buf = calloc<Uint8>(name.length + payload.length + 1);
  try {
    final body = buf.elementAt(name.length);
    buf.asTypedList(name.length).setAll(0, name);
    body.asTypedList(payload.length).setAll(0, payload);
    return _check(buf, name.length, body, payload.length);
  } finally {
    calloc.free(buf);
  }
}
