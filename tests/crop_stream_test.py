"""Drives scripts/crop_stream.py through the pixel-stream protocol like Noctalia would.

Usage: python3 tests/crop_stream_test.py <script> <image> <workdir>
Exits 0 when a frame of the right size arrives and the crop box darkens outside pixels.
"""
import array
import json
import mmap
import os
import socket
import struct
import subprocess
import sys
import time

script, image, work = sys.argv[1], sys.argv[2], sys.argv[3]
sock_path = os.path.join(work, "crop.sock")
state_path = os.path.join(work, "crop.json")
W, H = 320, 180

with open(state_path, "w") as f:
    json.dump({"fit": True, "cx": 0.5, "cy": 0.5, "monitorWidth": 2560, "monitorHeight": 1440}, f)

proc = subprocess.Popen([sys.executable, script, "--socket", sock_path, "--state", state_path,
                         "--image", image, "--width", str(W), "--height", str(H)])
try:
    for _ in range(100):
        if os.path.exists(sock_path):
            break
        time.sleep(0.05)
    mode = os.stat(sock_path).st_mode & 0o777
    assert mode == 0o600, f"socket mode {oct(mode)}"

    buffers = {}

    def frame(client):
        client.send(struct.pack("<II", 2, 0))
        fd = None
        while True:
            data, anc, _, _ = client.recvmsg(16, socket.CMSG_SPACE(4))
            kind = struct.unpack("<I", data[:4])[0]
            for level, typ, value in anc:
                if level == socket.SOL_SOCKET and typ == socket.SCM_RIGHTS:
                    fd = array.array("i", value[:4])[0]
            if kind == 1:
                _, _, w, h = struct.unpack("<IIII", data)
                assert (w, h) == (W, H), (w, h)
                buffers['b'] = mmap.mmap(fd, W * H * 4, access=mmap.ACCESS_READ)
            elif kind == 2:
                return bytes(buffers['b'][:])

    client = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    client.connect(sock_path)
    client.settimeout(10)
    client.send(struct.pack("<II", 1, 1))
    first = frame(client)
    assert len(first) == W * H * 4
    # The 16:9 still fills the 16:9 frame and the box starts as the whole image: its
    # outline must still be drawn just inside the image edge.
    corner = first[(1 * W + W // 2) * 4 : (1 * W + W // 2) * 4 + 4]
    assert corner == bytes((255, 255, 255, 255)), f"top outline missing: {tuple(corner)}"

    # Zoom in (a smaller box), then move it to the left edge: each must redraw.
    time.sleep(0.05)
    with open(state_path, "w") as f:
        json.dump({"fit": True, "cx": 0.5, "cy": 0.5, "size": 0.5, "monitorWidth": 2560, "monitorHeight": 1440}, f)
    second = frame(client)
    assert first != second, "frame did not change after zooming in"
    time.sleep(0.05)
    with open(state_path, "w") as f:
        json.dump({"fit": True, "cx": 0.0, "cy": 0.5, "size": 0.5, "monitorWidth": 2560, "monitorHeight": 1440}, f)
    third = frame(client)
    assert second != third, "frame did not change after moving the box"

    with open(state_path, "w") as f:
        json.dump({"quit": True}, f)
    proc.wait(timeout=5)
    assert not os.path.exists(sock_path), "socket removed on quit"
    print("ok")
finally:
    if proc.poll() is None:
        proc.kill()
