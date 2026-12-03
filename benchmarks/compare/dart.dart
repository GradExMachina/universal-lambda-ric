// @dart=2.9
import 'client.dart';

Future<void> main(List<String> args) async {
  final c = Client();
  for (int i = 0; i < int.parse(args[1]); i++) {
    final event = await c.getNextInvocation();
    final ops = event.response["InitialExecutionState"]["Operations"] as List;
    int n = ops.length;
    for (final op in ops) {
      if (op["StepDetails"] != null) n += (op["StepDetails"]["Result"] as String).length;
    }
    final response = await c.postInvocationResponse(InvocationResult(event.requestId, n));
    await response.drain<void>();
  }
}
