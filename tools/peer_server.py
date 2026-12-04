#!/usr/bin/env python3
"""
NetProbe 对端服务端。零依赖，Python 3.8+。

用法：
    python3 peer_server.py                 # 监听 0.0.0.0:5201，可连续接受多次测试
    python3 peer_server.py --port 6000

控制通道走行分隔 JSON，数据走独立连接，二者互不阻塞。
"""

import argparse
import json
import socket
import struct
import threading
import time

HDR = struct.Struct("!II")          # seq + ts(us)
CHUNK = 256 * 1024


def now_us() -> int:
    return int(time.monotonic() * 1_000_000) & 0xFFFFFFFF


class LineSock:
    def __init__(self, sock):
        self.s = sock
        self.buf = b""
        sock.settimeout(0.5)

    def send(self, obj):
        try:
            self.s.sendall((json.dumps(obj) + "\n").encode())
        except OSError:
            pass

    def recv(self, timeout):
        end = time.time() + timeout
        while True:
            if b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                line = line.strip()
                if line:
                    try:
                        return json.loads(line)
                    except json.JSONDecodeError:
                        continue
                continue
            if time.time() > end:
                return None
            try:
                chunk = self.s.recv(8192)
            except socket.timeout:
                continue
            except OSError:
                return None
            if not chunk:
                return None
            self.buf += chunk


class Stats:
    def __init__(self):
        self.lock = threading.Lock()
        self.rx = 0
        self.tx = 0
        self.max_seq = 0
        self.received = 0
        self.jitter = 0.0
        self.last_transit = 0.0
        self.have_last = False
        self.started = False

    def add_rx(self, n):
        with self.lock:
            self.rx += n

    def add_tx(self, n):
        with self.lock:
            self.tx += n

    def record(self, seq, ts_us, recv_us, n):
        with self.lock:
            if not self.started:
                self.started = True
                self.max_seq = seq
            elif seq > self.max_seq:
                self.max_seq = seq
            self.received += 1
            self.rx += n
            transit = ((recv_us - ts_us) & 0xFFFFFFFF) / 1000.0
            if self.have_last:
                self.jitter += (abs(transit - self.last_transit) - self.jitter) / 16.0
            self.last_transit = transit
            self.have_last = True

    def snapshot(self):
        with self.lock:
            expected = self.max_seq + 1 if self.started else 0
            return {
                "rxBytes": self.rx,
                "txBytes": self.tx,
                "lost": max(0, expected - self.received),
                "expected": expected,
                "jitterMs": round(self.jitter, 3),
            }


def tcp_writer(sock, block, stop, stats):
    payload = b"\x5a" * block
    while not stop.is_set():
        try:
            sock.sendall(payload)
            stats.add_tx(block)
        except OSError:
            break


def tcp_reader(sock, stop, stats):
    buf = bytearray(CHUNK)
    mv = memoryview(buf)
    sock.settimeout(0.2)
    while not stop.is_set():
        try:
            n = sock.recv_into(mv)
        except socket.timeout:
            continue
        except OSError:
            break
        if n == 0:
            break
        stats.add_rx(n)


def udp_blaster(sock, dest, size, rate_bps, stop, stats):
    pkt = bytearray(size)
    seq = 0
    if rate_bps <= 0:
        while not stop.is_set():
            HDR.pack_into(pkt, 0, seq & 0xFFFFFFFF, now_us())
            try:
                sock.sendto(pkt, dest)
                stats.add_tx(size)
            except OSError:
                pass
            seq += 1
        return

    budget = 0.0
    last = time.monotonic()
    while not stop.is_set():
        now = time.monotonic()
        dt = now - last
        if dt < 0.001:
            time.sleep(0.0004)
            continue
        last = now
        budget = min(budget + rate_bps / 8.0 * dt, size * 64)
        while budget >= size and not stop.is_set():
            HDR.pack_into(pkt, 0, seq & 0xFFFFFFFF, now_us())
            try:
                sock.sendto(pkt, dest)
                stats.add_tx(size)
            except OSError:
                pass
            budget -= size
            seq += 1


def udp_receiver(sock, stop, stats, peer):
    buf = bytearray(65536)
    mv = memoryview(buf)
    sock.settimeout(0.2)
    while not stop.is_set():
        try:
            n, addr = sock.recvfrom_into(mv)
        except socket.timeout:
            continue
        except OSError:
            continue
        if n <= 0:
            continue
        # 探测包只有 1 字节（刻意小于帧头），只用来学习对端地址，不计入统计
        with peer["lock"]:
            peer["addr"] = addr
        if n >= HDR.size:
            seq, ts = HDR.unpack_from(buf, 0)
            stats.record(seq, ts, now_us(), n)


def handle_session(conn, addr, args):
    print(f"[netprobe] 客户端 {addr[0]}:{addr[1]} 已连接")
    ch = LineSock(conn)
    stats = Stats()
    stop = threading.Event()
    threads = []
    data_srv = None
    udp_sock = None
    data_conns = []
    peer = {"lock": threading.Lock(), "addr": None}
    cfg = {}
    acceptor = None

    def start_accept(n):
        def run():
            data_srv.settimeout(0.5)
            while len(data_conns) < n and not stop.is_set():
                try:
                    c, _ = data_srv.accept()
                except socket.timeout:
                    continue
                except OSError:
                    return
                data_conns.append(c)
        t = threading.Thread(target=run, daemon=True)
        t.start()
        return t

    try:
        while True:
            msg = ch.recv(1.0)
            if msg is None:
                if not threads and cfg == {}:
                    break
                continue

            cmd = msg.get("cmd")

            if cmd == "hello":
                data_srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                data_srv.bind((args.bind, 0))
                data_srv.listen(16)
                udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                udp_sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 * 1024 * 1024)
                udp_sock.bind((args.bind, 0))
                ch.send({"cmd": "ready",
                         "dataPort": data_srv.getsockname()[1],
                         "udpPort": udp_sock.getsockname()[1]})
                print(f"[netprobe] 数据 {data_srv.getsockname()[1]} / UDP {udp_sock.getsockname()[1]}")

            elif cmd == "config":
                cfg = msg
                if msg.get("transport") == "udp" and msg.get("direction") == "bidirectional":
                    ch.send({"cmd": "ok", "ok": False, "message": "UDP 不支持双向"})
                    continue
                if msg.get("transport") == "tcp" and data_srv is not None:
                    acceptor = start_accept(max(1, msg.get("streams", 1)))
                ch.send({"cmd": "ok", "ok": True})
                print(f"[netprobe] 配置 {msg.get('transport')}/{msg.get('direction')} "
                      f"streams={msg.get('streams')} block={msg.get('block')}")

            elif cmd == "start":
                stop.clear()
                direction = cfg.get("direction", "download")
                transport = cfg.get("transport", "tcp")
                block = max(1024, cfg.get("block", 65536))
                rate = cfg.get("udpRateBps", 0) or 0
                psize = max(64, cfg.get("udpPacket", 1200))

                if transport == "tcp":
                    if acceptor:
                        acceptor.join(timeout=10)
                    for c in data_conns:
                        if direction in ("upload", "bidirectional"):
                            t = threading.Thread(target=tcp_reader, args=(c, stop, stats), daemon=True)
                            t.start(); threads.append(t)
                        if direction in ("download", "bidirectional"):
                            t = threading.Thread(target=tcp_writer, args=(c, block, stop, stats), daemon=True)
                            t.start(); threads.append(t)
                    print(f"[netprobe] 开始 {transport}/{direction}，{len(data_conns)} 条连接")
                else:
                    t = threading.Thread(target=udp_receiver, args=(udp_sock, stop, stats, peer), daemon=True)
                    t.start(); threads.append(t)
                    if direction == "download":
                        waited = 0
                        while peer["addr"] is None and waited < 3000:
                            time.sleep(0.05); waited += 50
                        if peer["addr"] is None:
                            print("[netprobe] 未收到探测包，无法确定下行目标")
                        else:
                            t = threading.Thread(target=udp_blaster,
                                                 args=(udp_sock, peer["addr"], psize, rate, stop, stats),
                                                 daemon=True)
                            t.start(); threads.append(t)
                    print(f"[netprobe] 开始 UDP/{direction} "
                          f"{'不限速' if rate <= 0 else f'{rate/1e6:.0f} Mbps'}")

                ch.send({"cmd": "started"})

            elif cmd == "ping":
                ch.send({"cmd": "pong", "t": msg.get("t")})

            elif cmd == "stop":
                stop.set()
                for t in threads:
                    t.join(timeout=2)
                snap = stats.snapshot()
                snap["cmd"] = "result"
                snap["elapsedMs"] = cfg.get("durationMs", 0)
                ch.send(snap)

                secs = max(0.001, cfg.get("durationMs", 1000) / 1000.0)
                print("─" * 54)
                print(f"  收到 {snap['rxBytes']/1e6:9.2f} MB  ({snap['rxBytes']*8/secs/1e6:8.1f} Mbps)")
                print(f"  发出 {snap['txBytes']/1e6:9.2f} MB  ({snap['txBytes']*8/secs/1e6:8.1f} Mbps)")
                if snap["expected"]:
                    loss = snap["lost"] / snap["expected"] * 100
                    print(f"  丢包 {snap['lost']}/{snap['expected']} ({loss:.2f}%)   "
                          f"抖动 {snap['jitterMs']:.2f} ms")
                print("─" * 54)
                break

            elif cmd == "bye":
                break
    except (OSError, KeyboardInterrupt):
        pass
    finally:
        stop.set()
        try:
            conn.close()
        except OSError:
            pass
        for c in data_conns:
            try:
                c.close()
            except OSError:
                pass
        for s in (data_srv, udp_sock):
            if s is not None:
                try:
                    s.close()
                except OSError:
                    pass


def serve(args):
    ctl = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    ctl.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    ctl.bind((args.bind, args.port))
    ctl.listen(4)
    print(f"[netprobe] 监听 {args.bind}:{args.port}，等待客户端连入…")

    try:
        while True:
            conn, addr = ctl.accept()
            handle_session(conn, addr, args)
            print("[netprobe] 会话结束，继续等待…\n")
    except KeyboardInterrupt:
        print("\n[netprobe] 退出")
    finally:
        ctl.close()


def main():
    ap = argparse.ArgumentParser(description="NetProbe 对端服务端")
    ap.add_argument("--port", type=int, default=5201, help="控制端口，默认 5201")
    ap.add_argument("--bind", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    args = ap.parse_args()

    ip = args.bind
    if ip == "0.0.0.0":
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            probe.connect(("8.8.8.8", 80))
            ip = probe.getsockname()[0]
        except OSError:
            ip = "127.0.0.1"
        finally:
            probe.close()

    print(f"[netprobe] 本机地址 {ip}，在 App 里填这个 IP + 端口 {args.port}\n")
    serve(args)


if __name__ == "__main__":
    main()
