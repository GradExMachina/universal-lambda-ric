#!/bin/sh
set -eu
dart=${DART_LEGACY:-dart}
mkdir -p dist/up/dart-src
cp benchmarks/compare/dart.dart dist/up/dart-src/main.dart
# Preserve the original language mode outside its package. The client
# imports only Dart standard libraries.
{ echo '// @dart=2.9'; cat dist/up/aws-lambda-dart-runtime/lib/client/client.dart; } >dist/up/dart-src/client.dart
"$dart" compile exe --no-sound-null-safety dist/up/dart-src/main.dart -o dist/up/dart
