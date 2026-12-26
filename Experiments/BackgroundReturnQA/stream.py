"""Serve generated HEVC test patterns to a single lab peer. No screen capture or control."""
import argparse
import ipaddress
import re
import select
import socket
import struct
import subprocess
import time


def make_clip(height):
    # 10 fps, a moving test chart. Repeating parameter sets allow resuming at the next IDR.
    args = ['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i',
            f'testsrc=size=640x{height}:rate=10:duration=4', '-pix_fmt', 'yuv420p',
            '-c:v', 'libx265', '-preset', 'ultrafast', '-x265-params',
            'log-level=error:pools=2:bframes=0:keyint=10:min-keyint=10:aud=1:repeat-headers=1',
            '-f', 'hevc', '-']
    frames = []
    for nal in re.split(b'\x00\x00\x00?\x01', subprocess.check_output(args, timeout=30)):
        if not nal:
            continue
        kind = (nal[0] >> 1) & 63
        if kind == 35:
            frames.append([])
        elif kind <= 34:
            if len(nal) <= 1150:
                frames[-1].append(nal)
            else:
                for i in range(2, len(nal), 1100):
                    fu = kind | (128 if i == 2 else 0) | (64 if i+1100 >= len(nal) else 0)
                    frames[-1].append(bytes([(49 << 1) | (nal[0] & 129), nal[1], fu]) + nal[i:i+1100])
    assert len(frames) == 40 and all(frames)
    return frames


def serve(host, peer, port, lifetime, behavior='pause'):
    ranges = [ipaddress.IPv4Network(x) for x in ('127.0.0.0/8', '10.0.0.0/8',
                                               '192.168.0.0/16', '172.16.0.0/12')]
    if not all(any(ipaddress.IPv4Address(x) in net for net in ranges) for x in (host, peer)):
        raise ValueError('Use local test addresses')
    if not 49000 < port <= 65535 or not 1 <= lifetime <= 410:
        raise ValueError('Use a temporary port and a bounded runtime')
    clips = {name: make_clip(h) for name, h in [('V', 400), ('M', 480)]}
    started = time.monotonic()

    def record(*items):
        print(round(time.time(), 3), *items, flush=True)

    with socket.socket() as listener, socket.socket(type=socket.SOCK_DGRAM) as udp:
        for s in (listener, udp):
            s.bind((host, port))
            s.setblocking(False)
        listener.listen(1)
        record('ready')
        client = target = None
        token = None
        session = total = sequence = frame = generation = 0
        due = started
        paused = True
        pending = b''
        while time.monotonic()-started < lifetime:
            timeout = max(0, min(0.3, due-time.monotonic())) if target and not paused else 0.3
            ready = select.select([listener, udp] + ([client] if client else []), [], [], timeout)[0]
            if listener in ready:
                other, address = listener.accept()
                if address[0] != peer or client is not None:
                    other.close()
                else:
                    client, pending = other, b''
                    client.setblocking(False)
                    session += 1
                    record('open', session)
            if client in ready:
                try:
                    chunk = client.recv(128)
                except ConnectionError:
                    chunk = b''
                pending += chunk
                if not chunk or len(pending) > 512:
                    client.close()
                    client = target = token = None
                    record('closed', session, total)
                    continue
                while b'\n' in pending:
                    line, pending = pending.split(b'\n', 1)
                    if token is None and re.fullmatch(rb'[VM][a-f0-9]{32}', line):
                        token, mode = line[1:], chr(line[0])
                        record('profile', session, mode)
                    elif line == b'pause':
                        if behavior == 'stream':
                            record('continuing', session, total)
                            continue
                        paused = True
                        if behavior == 'drop':
                            record('disconnected', session, total)
                            client.close()
                            client = target = token = None
                            break
                        record('paused', session, total)
                    elif line == b'resume':
                        paused = False
                        generation = (generation % 63) + 1
                        due = time.monotonic()
                        frame = 0
                        record('resume', session, generation, total)
                        try:
                            client.sendall(bytes([generation]))
                        except ConnectionError:
                            client.close()
                            client = target = token = None
                            break
            if udp in ready:
                data, origin = udp.recvfrom(128)
                if origin[0] == peer and token and data == token:
                    target = origin
            if client and target and not paused and time.monotonic() >= due:
                nals = clips[mode][frame % 40]
                for i, nal in enumerate(nals):
                    sequence = (sequence+1) % 65536
                    packet = struct.pack('!BBHII', 128, 228 if i+1 == len(nals) else 100,
                                         sequence, (generation << 26) + (frame+1)*9000, 91)
                    total += udp.sendto(packet+nal, target)
                frame += 1
                if frame % 100 == 0:
                    record('stream', session, generation, frame, total)
                # Bound unattended traffic even when the receiving app disappears.
                if frame >= 4000:
                    paused = True
                due = max(due + 0.1, time.monotonic())


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--host', default='127.0.0.1')
    parser.add_argument('--peer', default='127.0.0.1')
    parser.add_argument('--port', type=int, required=True)
    parser.add_argument('--seconds', type=int, default=300)
    parser.add_argument('--behavior', choices=['pause', 'stream', 'drop'], default='pause')
    params = parser.parse_args()
    serve(params.host, params.peer, params.port, params.seconds, params.behavior)
