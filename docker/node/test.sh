#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
platform=${PLATFORM:-linux/$(docker version --format '{{.Server.Arch}}')}
hooks=${SNAPSTART_HOOKS:-0}
for base in aws node; do
    for mode in legacy receiveJson; do
        image="universal-ric-test:$base-$mode-hooks$hooks-${platform##*/}"
        docker buildx build --platform "$platform" --provenance=false --load \
            -f docker/node/Dockerfile --target "$base-test" \
            --build-arg JSON_MODE="$mode" --build-arg SNAPSTART_HOOKS="$hooks" -t "$image" .
        docker run --rm --platform "$platform" --network none --read-only \
            --user 10001:10001 --tmpfs /tmp --entrypoint node \
            "$image" /var/task/check.cjs "$base" "$hooks"
        if [[ "$base" == aws ]]; then
            id=$(docker run --rm --detach --platform "$platform" --network none \
                --read-only --user 10001:10001 --tmpfs /tmp "$image")
            trap 'docker stop --time 2 "$id" >/dev/null' EXIT
            docker exec "$id" node /var/task/emulator.mjs
            docker stop --time 2 "$id" >/dev/null
            trap - EXIT
        fi
    done
done
