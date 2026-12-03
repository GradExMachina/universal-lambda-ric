#!/bin/sh
# Run only in a disposable build stage, in the application's module.
set -eu
module=github.com/aws/aws-lambda-go
test "$(go list -m -f '{{.Version}}' "$module")" = v1.55.1
go mod download "$module"
src=$(go list -m -f '{{.Dir}}' "$module")
test ! -e /ric/aws
cp -r "$src" /ric/aws
chmod -R u+w /ric/aws
# Keep the SDK's invocation loop, marshaler, context, panic and trace handling.
sed -i -e '1i// Modified for universal-lambda-ric. See universal.go for the replacement methods.' \
    -e 's/\*invoke) success(/\*invoke) httpSuccess(/' \
    -e 's/\*invoke) failure(/\*invoke) httpFailure(/' \
    -e 's/\*runtimeAPIClient) next(/\*runtimeAPIClient) httpNext(/' \
    /ric/aws/lambda/runtime_api_client.go
cp /ric/transport.go.in /ric/aws/lambda/universal.go
go mod edit -replace "$module=/ric/aws" -replace fadews.local/ric=/ric/bindings/go \
    -require fadews.local/ric@v0.0.0
