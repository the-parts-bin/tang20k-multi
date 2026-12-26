#!/usr/bin/env python3
"""What the board's USB ports see: usbdiag.py [--listen SECONDS]. Needs usbdiag.fs in the FPGA
(README in top.sv). Prints the lines' state, and the packets of the enumeration."""
import argparse, os, select, struct, termios, time

PID = {0xE1: "OUT", 0x69: "IN", 0xA5: "SOF", 0x2D: "SETUP", 0xC3: "DATA0", 0x4B: "DATA1", 0xD2: "ACK", 0x5A: "NAK", 0x1E: "STALL"}


def port(path="/dev/ttyUSB1"):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY)
    a = termios.tcgetattr(fd)
    a[0] = a[1] = a[3] = 0
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[4] = a[5] = termios.B1000000
    termios.tcsetattr(fd, termios.TCSANOW, a)
    termios.tcflush(fd, termios.TCIOFLUSH)
    return fd


def dump(fd):
    termios.tcflush(fd, termios.TCIFLUSH)
    os.write(fd, b"d")
    b, end = b"", time.time() + 3
    while len(b) < 32800 and time.time() < end:
        if select.select([fd], [], [], 0.3)[0]:
            b += os.read(fd, 65536)
    if len(b) != 32800 or b[:4] != b"UBDG":
        raise SystemExit(f"no answer from the FPGA ({len(b)} bytes)")
    return b


def packets(ev):
    """Low speed: J is D- high. 8 clocks a bit."""
    out, t, bits, busy, host, start = [], 0, [], False, 0, 0
    for i, e in enumerate(ev):
        dm, dp, oe, n = e >> 15 & 1, e >> 14 & 1, e >> 13 & 1, (e & 0x1FFF) + 1
        k = round(n / 8)
        if (dm, dp) == (0, 1) and not busy:
            busy, bits, start, host = True, [], t, oe
        if busy:
            if dm == dp:
                out.append((start, host, bits))
                busy = False
            else:
                bits += [dm] * min(k, 20)
                if k > 12:
                    out.append((start, host, bits)); busy = False
        t += n
        if dm == dp == 0 and n > 24000:
            out.append((t - n, 2, n))
    return out, t


def decode(bits):
    raw, was, ones = [], 1, 0
    for b in bits:
        d = int(b == was); was = b
        if ones == 6:
            ones = 0
            continue
        ones = ones + 1 if d else 0
        raw.append(d)
    raw = raw[8:]
    return bytes(sum(raw[i + k] << k for k in range(8)) for i in range(0, len(raw) - 7, 8))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--listen", type=float, default=0)
    ap.add_argument("--packets", type=int, default=120)
    a = ap.parse_args()
    fd = port()
    os.write(fd, b"r")
    time.sleep(1.5)
    b = dump(fd)
    n = struct.unpack_from("<HH", b, 6)
    count = struct.unpack_from("<HH", b, 10)
    for p in 0, 1:
        ev = struct.unpack_from("<8192H", b, 32 + 16384 * p)[:n[p]]
        lv = b[5] >> 3 * p & 7
        idle = {}
        for e in ev:
            idle[e >> 13] = idle.get(e >> 13, 0) + (e & 0x1FFF) + 1
        print(f"\nport {p}: type {b[4] >> 2 * p & 3}, D- {lv >> 2} D+ {lv >> 1 & 1}, {len(ev)} events, {count[p]} reports, "
              f"last {b[16 + 8 * p:24 + 8 * p].hex(' ')}")
        print("  time by state:", ", ".join(f"D-{k >> 2} D+{k >> 1 & 1}{' host' if k & 1 else ''}: {v / 12000:.1f} ms" for k, v in sorted(idle.items())))
        pk, t = packets(ev)
        last = None
        shown = 0
        for s, host, bits in pk:
            if host == 2:
                txt = f"reset or nobody there, {bits / 12000:.1f} ms"
            else:
                d = decode(bits)
                if not d:
                    continue
                txt = f"{'host  ' if host else 'device'} {PID.get(d[0], '?'):6}{d.hex(' ')}"
            if txt != last and shown < a.packets:
                print(f"  {s / 12000:9.3f} ms  {txt}")
                shown += 1
            last = txt
    end = time.time() + a.listen
    seen = {}
    while time.time() < end:
        b = dump(fd)
        for p in 0, 1:
            r = b[16 + 8 * p:24 + 8 * p]
            if seen.get(p) != r:
                print(f"port {p}: type {b[4] >> 2 * p & 3} {r.hex(' ')}", flush=True)
                seen[p] = r


main()
