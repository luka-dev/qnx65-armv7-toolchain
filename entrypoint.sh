#!/bin/sh
# Prepend user/bundled toolchains under /opt/tools/*/bin to PATH at container
# start (works for both baked-in COPYs and runtime `-v host/tools:/opt/tools`).
# Skip gas-compat: its plain-named `as` is an ARM cross-assembler shim meant
# ONLY for explicit `-B/opt/tools/gas-compat/bin` and must NEVER shadow the
# host x86-64 /usr/bin/as on PATH.
for d in /opt/tools/*/bin; do
    case "$d" in
        /opt/tools/gas-compat/bin) continue ;;
    esac
    [ -d "$d" ] && PATH="$d:$PATH"
done
export PATH
[ "$#" -eq 0 ] && exec bash
exec "$@"
