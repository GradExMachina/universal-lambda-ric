import 'dart:convert';
import 'dart:io';
import '../generated/model.dart';

void main() {
  final raw = jsonDecode(File('json/tests/event.json').readAsStringSync());
  final e = LambdaEvent<List<int>>.fromJson(raw, (xs) => List<int>.from(xs));
  if (e.context.identity!.identityPoolId != 'pool' ||
      e.context.deadline != 1900000000000 ||
      e.context.xray_trace_id != null ||
      e.payload.last != 3) throw StateError('unexpected event');
}
