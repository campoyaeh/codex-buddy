"""Publish a complete, validated avatar directory in one atomic filesystem operation."""
import ctypes
from contextlib import contextmanager
import os
from pathlib import Path
import shutil
import sys
import tempfile


def fingerprint(folder):
    return {p.relative_to(folder): (st.st_ino, st.st_size, st.st_mtime_ns, st.st_mode)
            for p in folder.rglob('*') for st in [p.lstat()]}


def exchange(staged, current):
    libc = ctypes.CDLL(None, use_errno=True)
    paths = os.fsencode(staged), os.fsencode(current)
    if sys.platform == 'darwin':
        result = libc.renamex_np(*paths, 2)  # RENAME_SWAP
    elif sys.platform.startswith('linux'):
        result = libc.renameat2(-100, paths[0], -100, paths[1], 2)  # RENAME_EXCHANGE
    else:
        raise OSError('Atomic publishing requires rename exchange on this filesystem')
    if result:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))


@contextmanager
def staged_publication(destination):
    """The old directory remains usable until the caller finishes all checks."""
    destination = Path(destination).resolve()
    before = fingerprint(destination)
    with tempfile.TemporaryDirectory(prefix='.story-publish-', dir=destination.parent) as temp:
        candidate = Path(temp) / 'avatars'
        shutil.copytree(destination, candidate, symlinks=True)
        yield candidate
        if fingerprint(destination) != before:
            raise RuntimeError('Avatar files changed during compilation; retry against the new originals')
        exchange(candidate, destination)
