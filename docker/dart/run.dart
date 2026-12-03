import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:aws_lambda_dart_runtime/aws_lambda_dart_runtime.dart' as aws;
import 'package:aws_lambda_dart_runtime/runtime/context.dart';
import 'ric.dart';

Future<void> runBuffered<T>(aws.Handler<T> handler,
    {Future<void> Function()? before,
    Future<void> Function(Uint8List)? after}) async {
  final client = Client(Platform.environment['AWS_LAMBDA_RUNTIME_API']!);
  try {
    await client.snapstart(before ?? () async {}, after ?? (_) async {});
    while (true) {
      final e = client.poll();
      List<int> response;
      try {
        final map = jsonDecode(utf8.decode(e.body)) as Map<String, dynamic>;
        final payload = map is T ? map as T : aws.Event.fromHandler(T, map) as T;
        final ctx = Context.fromNextInvocation(aws.NextInvocation(
            requestId: e.id, invokedFunctionArn: e.fields[3]));
        final result = await handler(ctx, payload);
        if (result.requestId != e.id) throw StateError("request mismatch");
        response = utf8.encode(jsonEncode(result.body));
      } catch (error, stack) {
        final failure = aws.InvocationError(error, stack);
        client.post(e, utf8.encode(jsonEncode(failure)), kind: "Dart.Error");
        continue;
      }
      client.post(e, response);
    }
  } finally {
    client.close();
  }
}
