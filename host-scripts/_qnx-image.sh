#!/bin/sh
# Shared image/variant resolver sourced by host-scripts/*.
# Honors:
#   QNX_IMAGE    base repository name (default: qnx65-armv7-toolchain)
#   QNX_VARIANT  explicit tag (or -V<tag> as the first CLI arg)
#   QNX_HOST_UID set to 1 to pass -u "$(id -u):$(id -g)" -e HOME=/tmp
#
# Sets:
#   QNX_IMG_REPO, QNX_IMG_REF, QNX_DOCKER_UID_ARGS

QNX_IMG_REPO=${QNX_IMAGE:-qnx65-armv7-toolchain}
QNX_PLAT=linux/amd64

qnx_resolve_image() {
    req_tag=$1
    if [ -n "$req_tag" ]; then
        case "$req_tag" in
            *:*) QNX_IMG_REF=$req_tag ;;
            *)   QNX_IMG_REF="$QNX_IMG_REPO:$req_tag" ;;
        esac
        if ! docker image inspect "$QNX_IMG_REF" >/dev/null 2>&1; then
            echo "image '$QNX_IMG_REF' not found - run: host-scripts/qnx-run.sh build $req_tag" >&2
            return 1
        fi
        return 0
    fi

    # No explicit variant: prefer :latest, fall back to any built compiler image.
    for cand in latest 15 rust go 8.5; do
        if docker image inspect "$QNX_IMG_REPO:$cand" >/dev/null 2>&1; then
            QNX_IMG_REF="$QNX_IMG_REPO:$cand"
            return 0
        fi
    done

    echo "no '$QNX_IMG_REPO' image found - run: host-scripts/qnx-run.sh build" >&2
    return 1
}

qnx_uid_args() {
    if [ "${QNX_HOST_UID:-0}" = "1" ]; then
        printf '%s\n' "-u" "$(id -u):$(id -g)" "-e" "HOME=/tmp"
    fi
}
