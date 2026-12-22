"""Phone-only timing relay for the host-only guest. Never retain packet content."""
import collections
import contextlib
import selectors
import socket
import subprocess
import threading
import time
import os
import sys
from lab import Lab, require


class Impairment:
    """Bounded to the replacement video stream in each new session."""
    def __init__(self, mode):
        self.mode = mode
        self.seen = {}
        self.held = []
        self.started = None
        self.final_window = None
        self.dropped = self.released = 0
        self.counts = collections.Counter()
        self.opening = collections.deque()
        self.first_release_ms = None

    def intercept(self, port, data, now):
        """Restrict startup faults to incoming guest media for this session."""
        if self.mode == 'silent':
            self.dropped += 1
            return True
        if self.mode != 'delay2200' or (self.first_release_ms is not None and not self.opening):
            return False
        # Only the opening window is held. Preserve ordering across ports
        # without keeping any payload on disk. Fail rather than lose packets.
        require(len(self.opening) < 8192 and len(data) <= 2048, 'startup-buffer-full')
        self.opening.append((port, data))
        return True

    def release_opening(self, now, send):
        if not self.opening or self.started is None or now < self.started + 2.2:
            return
        if self.first_release_ms is None:
            self.first_release_ms = round((now-self.started)*1000)
        # Pace the backlog so the receiver can process the burst.
        for _ in range(min(16, len(self.opening))):
            send(*self.opening.popleft())
            self.released += 1

    def begin_final_loss(self):
        if self.mode == 'finalLoss' and self.final_window is None:
            self.final_window = 0
            print('final-window', int(time.time()*1000), flush=True)

    def video(self, data):
        if self.mode in ('clean','delay2200','silent','closeIdle','interruptIdle'):
            return (data,)
        stream = data[8:12]
        if stream not in self.seen:
            require(len(self.seen) < 64, 'Too many streams')
            self.seen[stream] = [len(self.seen) + 1, 0]
        record = self.seen[stream]
        index, n = record
        record[1] += 1
        if index != 2:
            return (data,)
        if self.final_window is not None:
            # Use the same bounded 2% loss as rate20, now relative to
            # the final phase on the existing replacement stream.
            offset = self.final_window
            self.final_window += 1
            if 80 <= offset < 600 and (offset-80) % 50 == 0:
                self.dropped += 1
                if self.dropped == 11:
                    print('final-drop', time.time_ns()//1000000, flush=True)
                return ()
        if self.started is None:
            self.started = time.monotonic()
        if self.mode == 'pause' and time.monotonic() - self.started < 2:
            self.dropped += 1
            return ()
        if self.mode == 'loss12' and 21 <= n < 33:
            self.dropped += 1
            return ()
        # Space a bounded loss burst evenly. A random 0.5% trial can easily
        # inject nothing during a short clip, making the case inconclusive.
        if self.mode.startswith("rate") and 80 <= n < 600 and (n-80) % (1000//int(self.mode[4:])) == 0:
            self.dropped += 1
            return ()
        if self.mode == "burst" or self.mode.startswith('late'):
            burst = self.mode == 'burst'
            if 21 <= n < (36 if burst else 22):
                self.held.append(data)
                return ()
            if self.held and n >= (129 if burst else 21 + int(self.mode[4:])):
                delayed, self.held = self.held, []
                self.released += len(delayed)
                return (data, *delayed)
        return (data,)


class Relay:
    def __init__(self, lab):
        self.lab = lab
        self.phone = lab.settings['phone']
        self.halt = threading.Event()
        self.rule = Impairment("clean")
        self.active = collections.Counter()
        self.lock = threading.Lock()
        self.close_idle_at = None
        self.closed_idle = False

    def pipe(self, source, port, rule):
        try:
            with source, socket.socket() as peer, selectors.DefaultSelector() as poll:
                if port == 22 and self.closed_idle and rule.mode == "interruptIdle":
                    print("held-greeting", int(time.time()*1000), flush=True)
                    if self.halt.wait(8):
                        return
                peer.settimeout(5)
                peer.bind((self.lab.up, 0))
                peer.connect((self.lab.ip, port))
                for a, b in ((source, peer), (peer, source)):
                    a.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    a.settimeout(5)
                    poll.register(a, selectors.EVENT_READ, b)
                while not self.halt.is_set() and poll.get_map():
                    if port == 22 and self.close_idle_at is not None:
                        with self.lock:
                            if (not self.closed_idle and not self.active[5900] and
                                    time.monotonic() >= self.close_idle_at):
                                self.closed_idle = True
                                print("test-closed-idle", int(time.time()*1000), flush=True)
                                return
                    for key, _ in poll.select(.25):
                        data = key.fileobj.recv(65536)
                        if data:
                            key.data.sendall(data)
                        else:
                            poll.unregister(key.fileobj)
                            with contextlib.suppress(OSError):
                                key.data.shutdown(socket.SHUT_WR)
        except OSError:
            pass  # The phone reports the actual transport outcome.
        finally:
            with self.lock:
                self.active[port] -= 1
                if port == 5900 and self.active[port] == 0:
                    if rule.first_release_ms is not None:
                        print("opening",rule.first_release_ms,len(rule.opening),flush=True)
                    if rule.mode in ("closeIdle", "interruptIdle") and not self.closed_idle:
                        self.close_idle_at = time.monotonic() + 6
                    rule.opening.clear()
                    print("packets", dict(rule.counts), flush=True)
                    print("fault", rule.mode, rule.released, rule.dropped, flush=True)
                print("closed",port,int(time.time()*1000),self.active[port],flush=True)

    def accept(self, listener, port):
        source, address = listener.accept()
        with self.lock:
            if address[0] != self.phone or self.active[port] >= 2:
                source.close()
                return
            # The greeting-only probe may overlap the original connection.
            # Both belong to one video session, regardless of close order.
            if port == 5900 and self.active[port] == 0:
                self.rule = Impairment((self.lab.root / 'mode').read_text().strip())
            rule = self.rule
            self.active[port] += 1
            # Keep the log in the same order as the active counts. The
            # original socket can close as the greeting is accepted.
            print("open", port, int(time.time()*1000), flush=True)
        threading.Thread(target=self.pipe, args=(source, port, rule), daemon=True).start()

    def run(self, header=None):
        with contextlib.ExitStack() as stack:
            target = f'{self.lab.ip}:5900'
            if header:
                from header import HeaderDelay
                target = stack.enter_context(HeaderDelay(self.lab, header))
            self.forward(target)

    def forward(self, target):
        lab = self.lab
        lab.route(self.phone)
        require(subprocess.check_output(lab.guest_command('stat -f%Su /dev/console'), timeout=10,
                                        text=True).strip() == lab.settings['user'], 'Guest inactive')
        # Map only the guest's loopback port used by the forwarded key check.
        # The phone still authenticates both the SSH host and the desktop key.
        options = ['IdentitiesOnly=yes', 'IdentityAgent=none', 'UserKnownHostsFile='+str(lab.guest/'qa-host'),
                   'GlobalKnownHostsFile=/dev/null', 'HostKeyAlgorithms=ssh-ed25519', 'StrictHostKeyChecking=yes',
                   'NumberOfPasswordPrompts=1', 'PreferredAuthentications=password', 'ConnectTimeout=5',
                   'ExitOnForwardFailure=yes', 'ServerAliveInterval=15', 'ServerAliveCountMax=2']
        args = ['/usr/bin/ssh','-F','/dev/null','-N','-T', *['-o'+s for s in options],
                '-R',f'127.0.0.1:{lab.screen}:{target}',lab.settings['user']+'@'+lab.ip]
        env = dict(os.environ, SSH_ASKPASS=str(lab.guest/'ask'), SSH_ASKPASS_REQUIRE='force')
        tunnel = subprocess.Popen(args, env=env, stdin=subprocess.DEVNULL)
        try:
            with contextlib.ExitStack() as stack:
                poll = stack.enter_context(selectors.DefaultSelector())
                phone_sockets = {}
                for port in range(5900,5903):
                    pair = []
                    for local in (lab.host,lab.up):
                        sock = stack.enter_context(socket.socket(socket.AF_INET,socket.SOCK_DGRAM))
                        sock.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,2*1024*1024)
                        sock.bind((local,port))
                        sock.setblocking(False)
                        pair.append(sock)
                    phone_sockets[port] = pair[0]
                    for i in (0,1):
                        poll.register(pair[i],selectors.EVENT_READ,(port,i,pair[1-i]))
                for local,remote in ((lab.ssh,22),(lab.screen,5900)):
                    sock = stack.enter_context(socket.socket())
                    sock.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
                    sock.bind((lab.host,local))
                    sock.listen(2)
                    poll.register(sock,selectors.EVENT_READ,remote)
                time.sleep(2)
                require(tunnel.poll() is None, "Reference tunnel unavailable")
                print('ready', flush=True)
                deadline = time.monotonic()+18*3600
                check = 0
                while time.monotonic() < deadline:
                    if time.monotonic() >= check:
                        check = time.monotonic()+.5
                        if self.rule.mode == 'finalLoss' and (lab.root/'final-window').exists():
                            self.rule.begin_final_loss()
                        if (lab.root/'stop-relay').exists() or (lab.root/'stop').exists() or os.getppid() == 1 or tunnel.poll() is not None:
                            break
                    if self.rule.opening:
                        with self.lock:
                            if self.rule.started is None and (lab.root/'udp-start').exists():
                                self.rule.started = float((lab.root/'udp-start').read_text())
                            self.rule.release_opening(time.monotonic(), lambda port, packet:
                                phone_sockets[port].sendto(packet,(self.phone, port)))
                    for key,_ in poll.select(.002 if self.rule.opening else .2):
                        if isinstance(key.data,int):
                            self.accept(key.fileobj,key.data)
                            continue
                        port,from_guest,out = key.data
                        data,address = key.fileobj.recvfrom(65536)
                        if address != ((lab.ip if from_guest else self.phone),port):
                            self.rule.counts['unmatched'] += 1
                            continue
                        self.rule.counts[(port,from_guest)] += 1
                        if from_guest and self.rule.mode in ('delay2200','silent'):
                            with self.lock:
                                if not self.active[5900] or self.rule.intercept(port,data,time.monotonic()):
                                    continue
                        frames = (data,)
                        if from_guest and len(data)>=12 and data[1]&127==100:
                            frames = self.rule.video(data)
                        for part in frames:
                            out.sendto(part,(self.phone if from_guest else lab.ip,port))
        finally:
            self.halt.set()
            tunnel.terminate()
            tunnel.wait(timeout=8)


if __name__ == '__main__':
    Relay(Lab(sys.argv[1])).run(sys.argv[2] if len(sys.argv)>2 else None)
