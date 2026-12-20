"""Controlled fallback-only checks. No screen samples, credentials or payloads logged."""
import json
import re
import select
import socket
import threading
import time

from lab import Lab, require


class HeaderDelay:
    """In the isolated QA guest's reverse forward only. Never used in the main matrix."""
    def __init__(self, lab, mode):
        require(mode in ('silent', 'partial', 'normal'), 'bad-header-case')
        self.lab, self.mode = lab, mode
        self.stop = threading.Event()
        self.greeted = threading.Event()
        self.pending = threading.Event()
        self.threads = []

    def __enter__(self):
        self.listener = socket.socket()
        self.listener.bind(('127.0.0.1', 0))
        self.listener.listen(2)
        self.listener.settimeout(.15)
        self.thread = threading.Thread(target=self.accept)
        self.thread.start()
        return '127.0.0.1:'+str(self.listener.getsockname()[1])

    def __exit__(self, *_):
        self.stop.set()
        self.thread.join()
        self.listener.close()
        for t in self.threads:
            t.join()

    def accept(self):
        while not self.stop.is_set():
            try:
                client, addr = self.listener.accept()
            except TimeoutError:
                continue
            if addr[0] != '127.0.0.1' or len(self.threads)>=8:
                client.close()
                continue
            t=threading.Thread(target=self.pipe,args=(client,self.pending.is_set()))
            self.threads.append(t)
            t.start()

    def pipe(self, client, greeting):
        try:
            with client, socket.socket() as server:
                server.bind((self.lab.up,0))
                server.settimeout(2)
                server.connect((self.lab.ip,5900))
                client.settimeout(2)
                if greeting:
                    # No client traffic is permitted on the extra stream.
                    server.settimeout(1)
                    banner=server.recv(12, socket.MSG_WAITALL)
                    require(len(banner)==12, 'missing-greeting')
                    client.sendall(banner)
                    self.greeted.set()
                    client.settimeout(1.5)
                    require(not client.recv(1), 'unexpected-write')
                    print('header greeting-closed', flush=True)
                    return
                sent=0
                armed=False
                while not self.stop.is_set():
                    for src in select.select([client,server],[],[],.15)[0]:
                        data=src.recv(65536)
                        if not data:
                            return
                        if src is server:
                            client.sendall(data)
                            continue
                        client_init=not armed and sent>128 and len(data)==1
                        sent+=len(data)
                        server.sendall(data)
                        if client_init:
                            armed=True
                            self.hold(client,server)
        except (OSError,RuntimeError):
            print('header pipe-error',flush=True)

    def hold(self,client,server):
        # The isolated ARD client sends a single-byte ClientInit after the
        # credential exchange. Leave its reply queued on the guest socket.
        # Confirm the real server is already answering before claiming delay.
        require(select.select([server],[],[],1)[0] and server.recv(1,socket.MSG_PEEK),'no-header')
        if self.mode=='partial':
            client.sendall(server.recv(1))
        print('header start',self.mode,flush=True)
        self.pending.set()
        start=time.monotonic()
        limit={'normal':0,'partial':2.6,'silent':4.5}[self.mode]
        while not self.stop.is_set() and time.monotonic()-start<limit:
            if self.greeted.wait(.02):
                break
        print('header released',int((time.monotonic()-start)*1000),int(self.greeted.is_set()),flush=True)


def check_header(mode,radio,events,baseline):
    require('header pipe-error' not in radio and radio.count('header start ')==1
            and 'header start '+mode in radio,'unverified-header-delay')
    markers=[line.split() for line in radio.splitlines() if line.startswith('header released ')]
    require(len(markers)==1,'missing-release')
    _,_,elapsed,probe=markers[0]
    expected=mode=='silent' and not baseline
    require(int(probe)==int(expected) and radio.count('header greeting-closed')==int(expected),
            'wrong-greeting-count')
    lower,upper={'partial':(2500,3500),'normal':(0,500),'silent':(4400,5500) if baseline else (1000,3200)}[mode]
    require(lower <= int(elapsed) <= upper,'wrong-delay')
    require(sum(e[1:3]==['stamp','standardStarted'] for e in events)==1 and
            sum(e[1]=='standardReady' for e in events)==1 and
            sum(e[1]=='standardPass' for e in events)==1 and
            sum(e[1]=='start' for e in events)==sum(e[1]=='connected' for e in events)==3
            and radio.splitlines().count('header greeting-closed')==int(expected)
            and sum(line.startswith('open 22 ') for line in radio.splitlines())==1, 'unexpected-restart')
    return int(elapsed)


def run(lab,name,mode,baseline):
    from driver import Driver,Case
    require(re.fullmatch('[a-zA-Z0-9_-]{1,35}',name),'invalid-run')
    d=Driver(lab,lab.root/name,header=mode)
    try:
        d.start()
        row=d.run('handoff',Case('standardVirtual',2))
        d.restored()
        require(not row.get('failed') and row['fallbacks']==1 and row['points']==6,'handoff-failed')
        events=[l.split()[1:] for l in (d.output/'handoff.events').read_text().splitlines()]
        radio=d.radio.read_text()
        elapsed=check_header(mode,radio,events,baseline)
        print(json.dumps(dict(name=name,mode=mode,baseline=baseline,observedMS=elapsed,
                              readyMS=row['changeMS'][-1],points=row['points'])),flush=True)
    finally:
        d.close()


if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lab')
    parser.add_argument('name')
    parser.add_argument('mode',choices=['silent','partial','normal'])
    parser.add_argument('--baseline',action='store_true')
    args=parser.parse_args()
    run(Lab(args.lab),args.name,args.mode,args.baseline)
