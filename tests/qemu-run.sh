#!/bin/sh
# Run an armle-v7 binary on real QNX 6.5 under QEMU and report what it printed
# plus its exit status.
#
#   tests/qemu-run.sh <binary> [variant|image:tag]   default variant: latest
#
# Env:
#   QNX_IMAGE           image repo (default: qnx65-armv7-toolchain)
#   QNX_QEMU_IMAGE      Docker image with qemu-system-arm (default: $QNX_IMAGE:qemu)
#   QNX_TEST_LIBSTDCXX  optional candidate libstdc++.so.6 to package into the IFS
#   QNX_QEMU_EXTRA      optional space-separated extra host files for /proc/boot
#   QNX_QEMU_SH         set to 1 to include /proc/boot/sh + /proc/boot/echo
#   QNX_QEMU_PIPE       set to 1 to start /sbin/pipe (enables pipe()/popen()/Command stdout)
#   QNX_QEMU_PRELOAD    optional LD_PRELOAD value set right before running <binary>
#   QNX_QEMU_ARGS       optional arguments passed to <binary>
#   QNX_QEMU_RANDOM     set to 1 to start random -t and symlink /dev/urandom
#   QNX_QEMU_NET        set to 1 to start io-pkt-v4 (CACHE_MSYNC=1) + lo0 127.0.0.1
#   QEMU_RUN_SECS       max seconds after `go` (default: 20)
#   QEMU_TIMEOUT        overall timeout in seconds (default: 70)
#   QEMU_KEEP_LOG       path to save the raw QEMU serial log
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=${1:?usage: qemu-run.sh <binary> [variant|image:tag]}
VAR=${2:-latest}
REPO=${QNX_IMAGE:-qnx65-armv7-toolchain}
case "$VAR" in
    *:*) IMG=$VAR ;;
    *)   IMG="$REPO:$VAR" ;;
esac
QEMU_IMG=${QNX_QEMU_IMAGE:-$REPO:qemu}
Q=$HERE/qemu

docker image inspect "$IMG" >/dev/null 2>&1 || { echo "$IMG not built" >&2; exit 1; }

USE_DOCKER_QEMU=0
if ! command -v qemu-system-arm >/dev/null 2>&1; then
    if docker image inspect "$QEMU_IMG" >/dev/null 2>&1; then
        USE_DOCKER_QEMU=1
    else
        echo "qemu-system-arm not installed on host and $QEMU_IMG not built" >&2
        echo "run: QNX_IMAGE=$REPO host-scripts/qnx-run.sh build qemu" >&2
        exit 1
    fi
fi

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
NAME=$(basename "$BIN")
cp "$BIN" "$WORK/$NAME"
cp "$Q/startup-virt" "$Q/libstartup.a" "$Q/devc-serdebug" "$WORK/"
if [ -n "${QNX_TEST_LIBSTDCXX:-}" ]; then
    cp "$QNX_TEST_LIBSTDCXX" "$WORK/libstdc++.so.6"
fi

EXTRA_NAMES=""
for ef in ${QNX_QEMU_EXTRA:-}; do
    eb=$(basename "$ef")
    cp "$ef" "$WORK/$eb"
    EXTRA_NAMES="$EXTRA_NAMES $eb"
done

{
cat <<EOF
[linker="(40;1;)qcc -bootstrap -nostdlib -Wl,--no-keep-memory -Vgcc_ntoarmv7%(m!=3,%(m!=6,%(e==0, -EL%)%(e==1, -EB%)%)%)%(h!=0, -Wl,-Ttext -Wl,0x%t%)%(d!=0, -Wl,-Tdata -Wl,0x%d%) -o%o %i %[M -L%^i -Wl,-uinit_%n -lmod_%n%] /w/libstartup.a -L/opt/qnx650/target/qnx6/armle-v7/lib -L/opt/qnx650/target/qnx6/armle-v7/usr/lib -llzo -lucl -ldrvr"]
[linker="(40;2;)cp %i %o"]
[image=0x40200000]
[virtual=armle-v7,raw] .bootstrap = {
    startup-virt -v -S
    PATH=:/proc/boot LD_LIBRARY_PATH=:/proc/boot procnto-smp -vvv
}
[+script] .script = {
    procmgr_symlink ../../proc/boot/libc.so.3 /usr/lib/ldqnx.so.2
    devc-serdebug -e -F -S
    waitfor /dev/ser1 4
    reopen /dev/ser1
    SYSNAME=nto
    PATH=/proc/boot
    LD_LIBRARY_PATH=/proc/boot
EOF
if [ "${QNX_QEMU_PIPE:-0}" = 1 ]; then
    cat <<EOF
    pipe &
    waitfor /dev/pipe 4
EOF
fi
if [ "${QNX_QEMU_RANDOM:-0}" = 1 ]; then
    cat <<EOF
    random -t
    waitfor /dev/random 4
    procmgr_symlink /dev/random /dev/urandom
EOF
fi
if [ "${QNX_QEMU_NET:-0}" = 1 ]; then
    cat <<EOF
    CACHE_MSYNC=1
    io-pkt-v4 &
    waitfor /dev/socket 6
    ifconfig lo0 127.0.0.1 up
EOF
fi
cat <<EOF
    display_msg "@@QNXRUN-START@@"
EOF
if [ -n "${QNX_QEMU_PRELOAD:-}" ]; then
    printf '    LD_PRELOAD=%s %s %s\n' "$QNX_QEMU_PRELOAD" "$NAME" "${QNX_QEMU_ARGS:-}"
else
    printf '    %s %s\n' "$NAME" "${QNX_QEMU_ARGS:-}"
fi
cat <<EOF
    display_msg "@@QNXRUN-END@@"
}
[type=link] /usr/lib/ldqnx.so.2=/proc/boot/libc.so.3
[type=link] /dev/console=/dev/ser1
[type=link] /tmp=/dev/shmem
[perms=+r,+x]
libc.so.3
libm.so.2
libsocket.so.3
procnto-smp
devc-serdebug
$NAME
EOF
if [ "${QNX_QEMU_SH:-0}" = 1 ]; then
    echo sh
    echo echo
fi
if [ "${QNX_QEMU_PIPE:-0}" = 1 ]; then
    echo pipe
fi
if [ "${QNX_QEMU_PIPE:-0}" = 1 ] || [ "${QNX_QEMU_NET:-0}" = 1 ]; then
    echo waitfor
fi
if [ "${QNX_QEMU_RANDOM:-0}" = 1 ]; then
    echo libz.so.2
    echo random
fi
if [ "${QNX_QEMU_NET:-0}" = 1 ]; then
    echo io-pkt-v4
    echo ifconfig
fi
for eb in $EXTRA_NAMES; do
    echo "$eb"
done
} > "$WORK/test.build"

docker run --rm --platform=linux/amd64 -v "$WORK":/w -w /w \
    -e QNX_TEST_BIN="$NAME" \
    -e QNX_QEMU_SH="${QNX_QEMU_SH:-0}" \
    -e QNX_QEMU_PIPE="${QNX_QEMU_PIPE:-0}" \
    -e QNX_QEMU_RANDOM="${QNX_QEMU_RANDOM:-0}" \
    -e QNX_QEMU_NET="${QNX_QEMU_NET:-0}" \
    "$IMG" sh -c '
T=/opt/qnx650/target/qnx6/armle-v7
cp $T/lib/libc.so.3 $T/lib/libm.so.2 $T/boot/sys/procnto-smp /w/ 2>/dev/null || true
cp $T/lib/libsocket.so.3 /w/ 2>/dev/null || cp $T/usr/lib/libsocket.so.3 /w/ 2>/dev/null || true
if [ "$QNX_QEMU_SH" = 1 ]; then
    cp $T/bin/sh $T/bin/echo /w/
fi
if [ "$QNX_QEMU_PIPE" = 1 ]; then
    cp $T/sbin/pipe $T/bin/waitfor /w/
fi
if [ "$QNX_QEMU_RANDOM" = 1 ]; then
    cp $T/usr/lib/libz.so.2 $T/usr/sbin/random /w/
fi
if [ "$QNX_QEMU_NET" = 1 ]; then
    cp $T/bin/waitfor $T/sbin/io-pkt-v4 $T/sbin/ifconfig /w/
fi
P=arm-unknown-nto-qnx6.5.0eabi
if $P-readelf -d "/w/$QNX_TEST_BIN" | grep -q "Shared library: .libstdc++.so.6."; then
    if [ ! -f /w/libstdc++.so.6 ]; then
        cp "$($P-g++ -print-file-name=libstdc++.so)" /w/libstdc++.so.6 || exit 1
    fi
    grep -qx "libstdc++.so.6" /w/test.build || echo libstdc++.so.6 >> /w/test.build
fi
export MKIFS_PATH=/w:$T/boot/sys:$T/bin:$T/sbin:$T/usr/sbin:$T/lib:$T/usr/lib
mkifs test.build ifs.bin' >"$WORK/mkifs.log" 2>&1 || {
    echo "mkifs failed:" >&2; tail -10 "$WORK/mkifs.log" >&2; exit 1; }

[ -n "${QEMU_DEBUG:-}" ] && { echo "--- WORK=$WORK ---" >&2; ls -l "$WORK" >&2; }
[ -f "$WORK/ifs.bin" ] || {
    echo "mkifs produced no image:" >&2; tail -8 "$WORK/mkifs.log" >&2
    cp "$WORK/test.build" /tmp/failed.build 2>/dev/null || true
    echo "(build file saved to /tmp/failed.build)" >&2; exit 1; }

mkdir -p "$WORK/fat"; mv "$WORK/ifs.bin" "$WORK/fat/"
LOG="$WORK/qemu.log"

cat > "$WORK/drive_qemu.py" <<'PY'
import os, re, select, subprocess, sys, time

bios, fat_dir, log_path, proc_name = sys.argv[1:5]
run_secs = float(os.environ.get("QEMU_RUN_SECS", "20"))
total_timeout = float(os.environ.get("QEMU_TIMEOUT", "70"))

cmd = [
    "qemu-system-arm", "-M", "virt", "-m", "256", "-cpu", "cortex-a15",
    "-bios", bios,
    "-drive", f"file=fat:rw:{fat_dir},format=raw,media=disk",
    "-display", "none", "-serial", "stdio",
]
proc = subprocess.Popen(
    cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=0
)

buf = b""
stage = 0
t0 = time.monotonic()
t_go = None
t_end_seen = None
exit_re = re.compile(rf"Process [0-9]+ \({re.escape(proc_name)}\) exited status=[0-9]+".encode())
sig_re = re.compile(b"terminated SIG[A-Z]+")
prompt_idx = 0

def send(s):
    try:
        proc.stdin.write(s)
        proc.stdin.flush()
    except BrokenPipeError:
        pass

try:
    fd = proc.stdout.fileno()
    while True:
        now = time.monotonic()
        if now - t0 > total_timeout:
            break
        if t_go is not None and now - t_go > run_secs:
            break
        if t_end_seen is not None and now - t_end_seen > 1.5:
            break

        r, _, _ = select.select([fd], [], [], 0.1)
        if r:
            chunk = os.read(fd, 4096)
            if not chunk:
                break
            buf += chunk

        if stage == 0:
            if b"Hit any key" in buf or b"autoboot" in buf or b"=> " in buf or (now - t0 > 3.0):
                send(b"\n")
                stage = 1
        elif stage == 1:
            pos = buf.find(b"=> ", prompt_idx)
            if pos != -1:
                prompt_idx = pos + 3
                send(b"virtio scan\n")
                stage = 2
        elif stage == 2:
            pos = buf.find(b"=> ", prompt_idx)
            if pos != -1:
                prompt_idx = pos + 3
                send(b"fatload virtio 0:1 0x40200000 ifs.bin\n")
                stage = 3
        elif stage == 3:
            pos = buf.find(b"=> ", prompt_idx)
            if pos != -1:
                prompt_idx = pos + 3
                send(b"go 0x40200000\n")
                t_go = now
                stage = 4
        elif stage == 4:
            if t_end_seen is None and b"@@QNXRUN-END@@" in buf:
                t_end_seen = now
            if b"@@QNXRUN-END@@" in buf and (exit_re.search(buf) or sig_re.search(buf)):
                time.sleep(0.15)
                while select.select([fd], [], [], 0.02)[0]:
                    c = os.read(fd, 4096)
                    if not c:
                        break
                    buf += c
                break
finally:
    try:
        proc.terminate()
        proc.wait(timeout=2)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    with open(log_path, "wb") as f:
        f.write(buf)
PY

if [ "$USE_DOCKER_QEMU" = 1 ]; then
    docker run --rm --platform=linux/amd64 \
        -v "$WORK":/w -v "$Q":/q:ro \
        -e QEMU_RUN_SECS="${QEMU_RUN_SECS:-20}" \
        -e QEMU_TIMEOUT="${QEMU_TIMEOUT:-70}" \
        --entrypoint python3 "$QEMU_IMG" \
        /w/drive_qemu.py /q/u-boot.bin /w/fat /w/qemu.log "$NAME" || true
else
    python3 "$WORK/drive_qemu.py" "$Q/u-boot.bin" "$WORK/fat" "$LOG" "$NAME" || true
fi

if ! grep -q '@@QNXRUN-START@@' "$LOG"; then
    echo "=== boot did not reach the program ===" >&2
    tail -15 "$LOG" >&2; exit 1
fi
awk '
  /@@QNXRUN-START@@/ { sub(/.*@@QNXRUN-START@@/, ""); inside = 1 }
  /@@QNXRUN-END@@/   { sub(/@@QNXRUN-END@@.*/, ""); if (length($0)) print; exit }
  /@@QNXRUN-EXIT=/     { next }
  inside && length($0) { print }
' "$LOG"
[ -n "${QEMU_KEEP_LOG:-}" ] && cp "$LOG" "$QEMU_KEEP_LOG"

if ! grep -q '@@QNXRUN-END@@' "$LOG"; then
    echo "warning: program did not return - hung, or crashed hard" >&2
    exit 1
fi
code=$(grep -oE "Process [0-9]+ \($NAME\) exited status=[0-9]+" "$LOG" | tail -1 | grep -oE '[0-9]+$' || true)
if [ -n "${code:-}" ] && [ "$code" != 0 ]; then
    echo "(exit status $code)" >&2
    exit "$code"
fi
if grep -qE 'terminated SIG' "$LOG"; then
    grep -oE 'Process [0-9]+ \([^)]*\) terminated SIG[A-Z]+[^ ]*( [a-z]+=[0-9a-fx]+)*' "$LOG" | tail -1 >&2
    exit 1
fi
if [ -z "$code" ]; then
    echo "program exit status missing (possible loader failure)" >&2
    exit 1
fi
exit 0
