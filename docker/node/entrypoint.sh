#!/bin/sh
set -eu
if [ "$#" -ne 1 ]; then
    echo 'Pass the handler as CMD ["index.handler"]' >&2
    exit 142
fi
export _HANDLER="$1"
export LAMBDA_TASK_ROOT="${LAMBDA_TASK_ROOT:-$PWD}"
exec node /opt/universal-ric/index.mjs
