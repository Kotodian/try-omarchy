#!/usr/bin/env python3
import fcntl
import hashlib
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

share = Path("/mnt/mac")
cache = Path.home() / ".cache/material-shell"
reply = share / ".try-video.reply"


def build(source, surface=False):
    if not share.is_mount() or not 32 <= source.stat().st_size <= 128 << 20:
        return
    cache.mkdir(parents=True, exist_ok=True)
    with (cache / "video.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with source.open("rb") as video:
            data = video.read((128 << 20) + 1)
        if len(data) > 128 << 20 or data[4:8] != b"ftyp":
            return
        digest = hashlib.sha256(data).digest()
        target = cache / "video.nv12"
        with tempfile.NamedTemporaryFile(dir=share, delete=False) as request:
            request.write(data)
        if surface:
            (share / ".try-surface.reply").unlink(missing_ok=True)
            os.replace(request.name, share / ".try-surface.request")
            return
        incoming = share / ".try-video.request"
        os.replace(request.name, incoming)
        for _ in range(240):
            time.sleep(.25)
            try:
                with reply.open("rb") as frames:
                    frames.seek(8000)
                    if frames.read(32) != digest:
                        continue
                    size = os.fstat(frames.fileno()).st_size
                    if not 8192 < size <= (2 << 30) + 8192:
                        return
                    if shutil.disk_usage(cache).free < size + (1 << 30):
                        return
                    frames.seek(0)
                    pending = cache / "video.pending"
                    try:
                        with pending.open("wb") as out:
                            shutil.copyfileobj(frames, out, 2 << 20)
                        if pending.stat().st_size == size:
                            pending.replace(target)
                    finally:
                        pending.unlink(missing_ok=True)
                    reply.unlink(missing_ok=True)
                    return
            except FileNotFoundError:
                continue
        incoming.unlink(missing_ok=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]), sys.argv[2:] == ["--surface"])
