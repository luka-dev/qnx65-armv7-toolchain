#!/usr/bin/env python3
"""Event-driven QEMU batch runner for QNX 6.5 IFS test suites.
Drives u-boot -> virtio scan -> fatload -> go 0x40200000 and stops cleanly as
soon as @@BATCH-END@@ appears or serial output goes idle after a crash/hang.
"""
import os
import select
import subprocess
import sys
import time

bios, fat_dir, log_path = sys.argv[1:4]
run_secs = float(os.environ.get("RUN_SECS", "90"))
idle_secs = float(os.environ.get("IDLE_SECS", "8"))
total_timeout = float(os.environ.get("RUN_TIMEOUT", "180"))
mem_mb = os.environ.get("QEMU_MEM", "1024")

cmd = [
    "qemu-system-arm", "-M", "virt", "-m", mem_mb, "-cpu", "cortex-a15",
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
t_last_out = t0
saw_start = False

def send(s: bytes):
    try:
        proc.stdin.write(s)
        proc.stdin.flush()
    except OSError:
        pass

try:
    while True:
        now = time.monotonic()
        if now - t0 > total_timeout:
            break
        if t_go is not None and (now - t_go) > run_secs:
            break
        if saw_start and (now - t_last_out) > idle_secs:
            # If .script stopped early (e.g. a crashing test aborted .script),
            # stop waiting instead of burning RUN_SECS.
            break
        r, _, _ = select.select([proc.stdout], [], [], 0.25)
        if not r:
            if proc.poll() is not None:
                break
            continue
        chunk = os.read(proc.stdout.fileno(), 8192)
        if not chunk:
            break
        buf += chunk
        t_last_out = time.monotonic()
        if stage == 0 and b"Hit any key to stop autoboot" in buf:
            send(b"\n")
            stage = 1
        if stage == 1 and b"=> " in buf:
            send(b"virtio scan\n")
            stage = 2
            mark = len(buf)
        elif stage == 2 and b"=> " in buf[mark:]:
            send(b"fatload virtio 0:1 0x40200000 ifs.bin\n")
            stage = 3
            mark = len(buf)
        elif stage == 3 and b"=> " in buf[mark:]:
            send(b"go 0x40200000\n")
            stage = 4
            t_go = time.monotonic()
        elif stage == 4:
            if not saw_start and b"@@BATCH-START@@" in buf:
                saw_start = True
            if b"@@BATCH-END@@" in buf:
                time.sleep(0.15)
                break
finally:
    try:
        proc.terminate()
        proc.wait(timeout=3)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    with open(log_path, "wb") as f:
        f.write(buf)
