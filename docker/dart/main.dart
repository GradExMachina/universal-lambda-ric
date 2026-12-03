import 'package:aws_lambda_dart_runtime/aws_lambda_dart_runtime.dart';
import 'run.dart';

final Handler<Map<String, dynamic>> handler = (context, event) async {
  final value = event['value'] as String;
  if (value == 'fail') throw Exception('fixture failure');
  return InvocationResult(context.requestId, {'id': context.requestId, 'n': value.length});
};

Future<void> main() => runBuffered(handler);
