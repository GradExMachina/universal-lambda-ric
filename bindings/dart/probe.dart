import 'ric.dart';
import 'dart:io';
import 'dart:convert';

Future<void> main(List<String> args) async {
  final c = Client(Platform.environment["AWS_LAMBDA_RUNTIME_API"]!);
  try {
    final test = Platform.environment["SNAP_TEST"];
    if (test != null) {
      await c.snapstart(() async {
        print("before");
        if (test == "before") throw StateError("before");
      }, (seed) async {
        if (seed.length != 32) throw StateError("seed");
        print("after " + seed.sublist(0, 8).toString());
        if (test == "after") throw StateError("after");
      });
      print("ready");
    } else if (args.isNotEmpty && args.first == 'binary') {
      final chunks = int.parse(args[2]);
      for (int i = 0; i < int.parse(args[1]); i++) {
        final e = c.poll();
        if (chunks == 0) {
          c.post(e, e.body, type: e.type);
        } else {
          final s = c.stream(e, e.type);
          try {
            for (int j = 0; j < chunks; j++) s.write(e.body);
            s.finish();
          } finally {
            s.abort();
          }
        }
      }
    } else if (args.isNotEmpty) {
      for (int i = 0; i < int.parse(args[1]); i++) {
        final e = c.poll();
        final ops = jsonDecode(utf8.decode(e.body))["InitialExecutionState"]
            ["Operations"] as List;
        int n = ops.length;
        for (final op in ops) {
          if (op["StepDetails"] != null)
            n += (op["StepDetails"]["Result"] as String).length;
        }
        c.post(e, utf8.encode(n.toString()));
      }
    } else {
      c.lifecycle(false, "Init", "{}");
      c.restore();
      c.lifecycle(true, "Restore", "{}");
      for (int i = 1; i <= 4; i++) {
        final e = c.poll();
        if (e.fields[0] != "1900000000000" ||
            e.fields.sublist(2, 7).join(",") !=
                "trace-123,arn:example,context,identity,tenant")
          throw StateError("fields");
        if (i == 1)
          c.post(e, e.body, type: e.type);
        else if (i == 2)
          c.post(e, utf8.encode("{}"), kind: "Handler", trace: "trace");
        else {
          final s = c.stream(e, e.type);
          try {
            s.write(utf8.encode("first"));
            if (stdin.readByteSync() != 121) throw StateError("ack");
            if (i == 3) {
              s.write([]);
              for (int j = 0; j < 4; j++) s.write(e.body);
              s.finish();
            } else
              s.finish("Midstream", "{}");
          } finally {
            s.abort();
          }
        }
      }
    }
  } finally {
    c.close();
  }
}
