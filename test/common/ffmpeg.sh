#!/usr/bin/bash

COMMON_RUNNER_ARGS=(
    --rm
    -v "$TEMP_SSH_DIR":/config/.ssh
)

ffmpeg_build_image() {
    local variant=$1
    docker buildx build -qt remote-ffmpeg-mod .. > /dev/null
    docker buildx build -qt "remote-ffmpeg-$variant" -f "./images/Dockerfile.test-$variant" . > /dev/null
}

ffmpeg_create_runner() {
    local variant=$1
    ffmpeg_build_image "$variant"
    docker run --name "remote-ffmpeg-$variant" \
        "${COMMON_RUNNER_ARGS[@]}" \
        "${RUNNER_ARGS[@]}" \
        "remote-ffmpeg-$variant" "${@:2}"
}

ffmpeg_create_daemon_runner() {
    local variant=$1
    local max_attempts=${DAEMON_BOOT_TIMEOUT:-300}
    local attempts=0
    ffmpeg_build_image "$variant"
    local name="forkable-remote-ffmpeg-$variant"
    docker run -d --name "$name" \
        "${COMMON_RUNNER_ARGS[@]}" \
        "${RUNNER_ARGS[@]}" \
        "remote-ffmpeg-$variant" bash -c "while [ ! -f ~/.exit ]; do sleep 1; done" > /dev/null
    until docker logs "$name" 2>&1 | grep -q '\[ls.io-init\] done.'; do
        if (( attempts++ >= max_attempts )); then
            echo "Timed out waiting for '$name' boot sequence ([ls.io-init] done. missing from logs)." >&2
            docker stop "$name" > /dev/null
            docker rm -f "$name" > /dev/null
            return 1
        fi
        sleep 1
    done
}

ffmpeg_daemon_exec() {
    local variant=$1
    docker exec -t "forkable-remote-ffmpeg-$variant" "${@:2}"
}

ffmpeg_destroy_daemon_runner() {
    local variant=$1
    ffmpeg_daemon_exec "$variant" bash -c "touch ~/.exit"
    docker stop "forkable-remote-ffmpeg-$variant" > /dev/null
}

ffmpeg_daemon_invoke() {
    local variant=$1
    local executable=$2
    ffmpeg_daemon_exec "$variant" /usr/bin/remote-ffmpeg/"$executable" "${@:3}"
}

ffmpeg_daemon_spawn() {
    local variant=$1
    local n=$2
    local -n o=$3
    local executable=$4

    local i tmp
    local -a pids
    local -a tmps

    ffmpeg_create_daemon_runner "$variant" || return 1

    for ((i=0; i<n; i++)); do
        tmp=$(mktemp)
        tmps[i]=$tmp

        ffmpeg_daemon_invoke "$variant" "$executable" "${@:5}" > "$tmp" 2>&1 &
        pids[i]=$!
    done

    for ((i=0; i<n; i++)); do
        wait "${pids[i]}"
        # shellcheck disable=SC2034
        o[i]=$( < "${tmps[i]}" )

        rm -f "${tmps[i]}"
    done

    ffmpeg_destroy_daemon_runner "$variant"
}

ffmpeg_invoke() {
    local variant=$1
    local executable=$2
    ffmpeg_create_runner "$variant" /usr/bin/remote-ffmpeg/"$executable" "${@:3}"
}

ffmpeg_md5() {
    sed -n 's/.*MD5=\([a-fA-F0-9]\{32\}\).*/\1/p'
}