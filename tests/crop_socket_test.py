"""What scripts/crop_stream.py does with whatever already sits at its socket path.

Usage: python3 -I tests/crop_socket_test.py <script>
The socket can live in the shared runtime folder, so only a dead socket of this user may be
replaced; a file, a link or a live socket is left exactly as it was and the server refuses.
"""
import importlib.util
import os
import socket
import sys
import tempfile
from pathlib import Path

spec = importlib.util.spec_from_file_location("crop_stream", sys.argv[1])
crop = importlib.util.module_from_spec(spec)
spec.loader.exec_module(crop)


def refused(path):
    try:
        server = crop.FrameServer(path, 32, 18)
    except RuntimeError:
        return True
    server.stop()
    return False


with tempfile.TemporaryDirectory() as work:
    work = Path(work)

    plain = work / "plain.sock"
    plain.write_text("someone's file")
    assert refused(plain), "a regular file must not be replaced"
    assert plain.read_text() == "someone's file", "the file is untouched"

    target = work / "target.txt"
    target.write_text("keep")
    link = work / "link.sock"
    link.symlink_to(target)
    assert refused(link), "a symlink must not be replaced"
    assert link.is_symlink() and target.read_text() == "keep"

    stale = work / "stale.sock"
    dead = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    dead.bind(str(stale))
    dead.close()
    server = crop.FrameServer(stale, 32, 18)
    assert stale.exists(), "a dead socket of ours is replaced by a working one"
    server.stop()
    assert not stale.exists(), "and removed again on stop"

    live_path = work / "live.sock"
    live = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    live.bind(str(live_path))
    live.listen(1)
    assert refused(live_path), "a socket in use is not taken over"
    assert live_path.exists()
    live.close()

print("crop socket: ok")
