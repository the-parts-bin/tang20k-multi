/* The USB host's firmware: two ports, each a keyboard, a mouse or a gamepad
 * (HID, or a wired Xbox 360 one), low or full speed. No hubs. SDCC, pdk15;
 * built and checked by mkfw.py.
 *
 * Every millisecond each port gets its start of frame (low speed: a
 * keep-alive), then each one transaction. So nothing one port does holds up the
 * other, except that only one is set up at a time. */
typedef unsigned char u8;

__sfr __at(0x10) CTRL;          /* port, full speed, reset of port 0, 1 */
__sfr __at(0x11) STAT;          /* any write: clears TICK */
__sfr __at(0x12) ADR;
__sfr __at(0x13) GO;            /* bytes to send; 80: and an answer */
__sfr __at(0x14) REP;
__sfr __at(0x15) TYP;
__sfr __at(0x16) DONE;
#ifdef DEBUG
__sfr __at(0x17) DBG;
#define LOG(a, b) { DBG = a; DBG = b; }
#else
#define LOG(a, b)
#endif
#define BUSY 1
#define DM   2
#define DP   4
#define OK   8
#define TICK 16

#define SOF 0xa5
#define SETUP 0x2d
#define OUT 0xe1
#define IN 0x69
#define DATA0 0xc3
#define DATA1 0x4b
#define ACK 0xd2
#define NAK 0x5a
#define STALL 0x1e

enum { KBD = 1, MOUSE, PAD, XBOX };
enum { NONE, RESET, DEVDESC, SETADDR, CFGDESC, SETCFG, IDLE, PROTO, REPDESC, MAGIC, LIGHT, READY };

/* The engine writes only to the RAM's upper half, and stops at its end. A
 * token, and the answer behind it (PID, 64 bytes, CRC16) */
__at(0xba) u8 tok[3];
__at(0xbd) u8 rx[67];
#define d (rx + 1)
__at(0xa8) u8 tx[14];           /* a data packet, and the handshake behind it */
u8 sof[3], ack;
u8 n;                           /* bytes of data in the answer */

/* The port at hand, and the other one */
struct port {
    u8 state, timer, err, type, fs, ep, tog;
    u8 xo, yo, xs, sgn, ho, hm, bo, id;     /* where a HID pad's report has things: bits */
    u8 x, y, b, s, again;               /* a pad's state */
    u8 gone;
} c, o;
u8 p, owner;                    /* owner: the port being set up, + 1 */
u8 resets, live, fast;          /* a bit a port: held in reset, gets frames, full speed */

/* Setting up */
u8 phase, addr, mps, cfg, intf, epo;
u8 dl, dt, dn, cand;
u8 item, left, v, first, page, un, sz, cnt, bits, neg, stop;
u8 us[4];
u8 i;

/* (__data: the pointers here are always to RAM) */
static u8 crc5(u8 a, u8 e) {
    u8 k, r = 0x1f, f;
    for (k = 11; k; k--) {
        f = r ^ a;
        r >>= 1;
        if (f & 1) r ^= 0x14;
        a >>= 1;
        if (k == 5) a = e;      /* 7 bits of address, 4 of endpoint */
    }
    return r ^ 0x1f;
}

static void send(u8 a, u8 cmd) {
    ADR = a;
    GO = cmd;
    while (STAT & BUSY);
}

static void token(u8 pid, u8 e) {
    tok[0] = pid;
    tok[1] = addr;
    if (e & 1) tok[1] |= 0x80;
    tok[2] = e >> 1;
    e = crc5(addr, e);
    e <<= 3;
    tok[2] |= e;
}


/* An IN. The answer's PID; 0: none, or damaged */
static u8 in(u8 e) {
    token(IN, e);
    rx[0] = 0;
    ADR = (u8)tok;
    GO = 0x83;
    while (STAT & BUSY);
    if (STAT & OK) {
        n = ADR;                /* (the ACK has to start within 1.3 us) */
        send((u8)&ack, 1);
        n -= 0xbd + 3;
        return rx[0];
    }
    if (rx[0] == NAK || rx[0] == STALL) return rx[0];
    return 0;
}

/* A SETUP's or an OUT's token and its data packet, len bytes in all */
static u8 out(u8 pid, u8 e, u8 len) {
    token(pid, e);
    send((u8)tok, 3);
    send((u8)tx, 0x80 | len);
    return tx[len];
}

static u8 req(u8 k) __naked {   /* type, request, value (low, high) of each step */
    k;
    __asm
    mov a, _req_PARM_1
    add a, #1
    pcadd a
    ret #0x80
    ret #6
    ret #0
    ret #1
    ret #0x00
    ret #5
    ret #1
    ret #0
    ret #0x80
    ret #6
    ret #0
    ret #2
    ret #0x00
    ret #9
    ret #1
    ret #0
    ret #0x21
    ret #0x0a
    ret #0
    ret #0
    ret #0x21
    ret #0x0b
    ret #0
    ret #0
    ret #0x81
    ret #6
    ret #0
    ret #0x22
    ret #0xc1
    ret #1
    ret #0
    ret #1
    __endasm;
}

/* tx: a DATA0 packet of k - 1 bytes, its CRC16 */
static void seal(u8 e) {
    u8 k, j, b, l, h;
    tx[0] = DATA0;
    l = h = 0xff;
    for (k = 1; k < e; k++) {
        b = tx[k];
        for (j = 8; j; j--) {
            u8 f = l ^ b;
            b >>= 1;
            l >>= 1;
            if (h & 1) l |= 0x80;
            h >>= 1;
            if (f & 1) { l ^= 0x01; h ^= 0xa0; }
        }
    }
    tx[k] = ~l;
    tx[k + 1] = ~h;
}

static void setup(void) {
    u8 k, j;
    j = c.state - DEVDESC;
    j <<= 2;
    for (k = 1; k < 5; k++) tx[k] = req(j++);
    for (; k < 9; k++) tx[k] = 0;
    if (c.state == SETCFG) tx[3] = cfg;
    if (c.state >= IDLE) tx[5] = intf;
    if (tx[1] & 0x80) {
        tx[7] = 255;
        if (c.state == DEVDESC) tx[7] = 8;
        if (c.state == MAGIC) { tx[7] = 20; tx[5] = 0; }
    }
    seal(9);
}

/* The configuration's descriptors, a byte at a time: the first interface that
 * is one of ours, and its first interrupt IN endpoint */
static void cfg_byte(void) {
    if (dn == 0) dl = v;
    else if (dn == 1) dt = v;
    else if (dt == 2) { if (dn == 5) cfg = v; }
    else if (dt == 4) {
        if (c.ep) { if (!epo) epo = 255; }      /* (the next interface's isn't ours) */
        else if (dn == 2) { intf = v; cand = epo = 0; }
        else if (dn == 5) item = v;
        else if (dn == 6) left = v;
        else if (dn == 7) {
            if (item == 3) {
                cand = PAD;
                if (left == 1) { cand = MOUSE; if (v == 1) cand = KBD; }
            } else if (item == 0xff && left == 0x5d && (v & 0x7f) == 1) cand = XBOX;
        }
    } else if (dt == 5 && dn == 2 && cand) {
        if (v & 0x80) { if (!c.ep) c.ep = v & 15; }
        else if (!epo) epo = v & 15;
    }
    if (++dn == dl) dn = 0;
}

/* A pad's report descriptor: where X, Y, the hat and the buttons are */
static void rep_item(void) {
    u8 k, t = item & 0xfc;
    if (t == 0x04) page = v;
    else if (t == 0x08) { if (cnt < 4) us[cnt++] = v; }
    else if (t == 0x14) neg = v;
    else if (t == 0x74) sz = v;
    else if (t == 0x94) un = v;
    else if (t == 0x84) {
        if (c.id) stop = 1;     /* the first report only */
        else c.id = v;
        bits = 8;
    } else if (t == 0x80) {
        if (!stop) {
            if (page == 9 && c.bo == 255) c.bo = bits;
            for (k = 0; un; un--, k++) {
                if (page == 1 && k < cnt) {
                    t = us[k];
                    if (t == 0x30) { c.xo = bits; c.xs = sz; c.sgn = neg & 0x80; }
                    if (t == 0x31) c.yo = bits;
                    if (t == 0x39) { c.ho = bits; c.hm = neg; }
                }
                bits += sz;
            }
        }
        cnt = 0;
    } else if (t == 0xa0 || t == 0xc0 || t == 0x90 || t == 0xb0) cnt = 0;
}

static void rep_byte(void) {
    if (left == 0) {
        item = v;
        left = v & 3;
        if (left == 3) left = 4;
        first = 1;
        v = 0;
        if (left == 0) rep_item();
        return;
    }
    /* (of 16 bits the low byte counts, but for a minimum: its sign) */
    if (!first && (item & 0xfc) != 0x14) v = dl;
    dl = v;
    first = 0;
    if (--left == 0) rep_item();
}

/* k bits of the report from off on */
static u8 field(u8 off, u8 k) {
    u8 r = 0, m = 1, q, j;
    q = off >> 3;
    q = d[q];
    for (j = off & 7; j; j--) q >>= 1;
    for (; k; k--) {
        if (q & 1) r |= m;
        m <<= 1;
        q >>= 1;
        off++;
        if (!(off & 7)) { j = off >> 3; q = d[j]; }
    }
    return r;
}

static u8 third(u8 a) { if (a <= 0x40) return 0; if (a >= 0xc0) return 0xff; return 0x7f; }

static u8 axis(u8 off) {
    u8 a, k = c.xs;
    if (off == 255) return 0x7f;
    if (k > 8) { off += k; off -= 8; k = 8; }
    a = field(off, k);
    for (; k < 8; k++) a <<= 1;
    if (c.sgn) a ^= 0x80;
    return third(a);
}

static void pad(void) {
    u8 h = 0, t;
    if (c.type == XBOX) {
        if (d[0] || d[1] != 0x14) return;
        t = d[2];
        h = t & 15;
        c.s = 0;
        if (t & 0x10) c.s = 0x20;       /* start */
        if (t & 0x20) c.s |= 0x10;      /* back */
        t = d[3];                       /* Y X B A in bits 7-4: to Y B A X; R L in 1-0 */
        c.s |= t & 3;
        c.b = t & 0x80;
        if (t & 0x40) c.b |= 0x10;
        if (t & 0x20) c.b |= 0x40;
        if (t & 0x10) c.b |= 0x20;
        c.x = third(d[7] ^ 0x80);
        c.y = third(d[9] ^ 0x7f);
    } else {
        if (c.id && d[0] != c.id) return;
        c.x = axis(c.xo);
        c.y = axis(c.yo);
        t = c.bo;
        if (t != 255) {
            c.b = field(t, 4) << 4;
            t += 4;                     /* buttons 5-10: L R L2 R2 select start */
            c.s = field(t, 6);
        }
        if (c.ho != 255) {
            t = field(c.ho, 4);
            t -= c.hm;
            if (t < 8) {
                if (t == 7 || t < 2) h = 1;
                if (t >= 1 && t < 4) h |= 8;
                if (t >= 3 && t < 6) h |= 2;
                if (t >= 5) h |= 4;
            }
        }
    }
    if (h & 1) c.y = 0;
    if (h & 2) c.y = 0xff;
    if (h & 4) c.x = 0;
    if (h & 8) c.x = 0xff;
}

static void tell(void) {
    u8 k;
    if (c.type < PAD)
        for (k = 0; k < 7; k++) { v = 0; if (k < n) v = d[k]; REP = v; }
    else {
        REP = c.x;
        REP = c.y;
        REP = 0x7f;
        REP = 0x7f;
        REP = 0x7f;
        REP = c.b;
        REP = c.s;
    }
    DONE = p;
}

/* The next step's request, those that don't concern the device left out */
static void next(void) {
    phase = 0;
    c.timer = 3;
    if (c.state == SETADDR) addr = 1;
    if (c.state == CFGDESC && !c.ep) { c.err = 255; return; }
    c.state++;
    if (c.state == IDLE && cand == XBOX) c.state = MAGIC;
    if (c.state == PROTO && cand == PAD) c.state++;
    if (c.state == REPDESC && cand != PAD) c.state = READY;
    if (c.state == MAGIC && cand != XBOX) c.state = READY;
    if (c.state == LIGHT && epo == 255) c.state = READY;
    if (c.state == READY) {
        c.type = cand;
        LOG(0x70 | cand, c.ep)
        c.tog = DATA1;
        c.err = 0;
        owner = 0;
    }
}

static void control(void) {
    u8 r, k;
    if (c.state == LIGHT) {     /* an Xbox pad's light on: player 1 or 2 */
        tx[1] = 1;
        tx[2] = 3;
        tx[3] = 6 + p;
        seal(4);
        r = out(OUT, epo, 6);
        LOG(0x1a, r)
        if (r == ACK || r == STALL || c.err > 20) next();
        return;
    }
    if (phase == 0) {
        setup();
        r = out(SETUP, 0, 11);
        LOG(0x10 | c.state, r)
        if (r != ACK) return;
        c.tog = DATA0;
        dn = left = bits = cnt = stop = 0;
        phase = 3;
        if (tx[1] & 0x80) phase = 1;
    } else if (phase == 1) {
        r = in(0);
        LOG(0x20 | c.state, r)
        if (r == STALL) { if (c.state > SETCFG) next(); return; }
        if (r == 0 || r == NAK || r == c.tog) return;
        c.tog = r;
        for (k = 0; k < n; k++) {
            v = d[k];
            LOG(0x80, v)
            if (c.state == CFGDESC) cfg_byte();
            else if (c.state == REPDESC) rep_byte();
            else if (c.state == DEVDESC && k == 7) mps = v;
        }
        if (n < mps || c.state == DEVDESC) phase = 2;
    } else if (phase == 2) {
        tx[0] = DATA1;
        tx[1] = tx[2] = 0;
        r = out(OUT, 0, 3);
        LOG(0x30 | c.state, r)
        if (r == ACK || r == STALL) next();
        else return;
    } else {
        r = in(0);
        LOG(0x40 | c.state, r)
        if (r == DATA1 || (r == STALL && c.state > SETCFG)) next();
        else return;
    }
    if (c.err != 255) c.err = 0;
}

static void drop(void) {
    LOG(0x50 | c.state, c.err)
    c.state = NONE;
    c.type = 0;
    c.timer = 100;
    live &= ~(u8)(p + 1);
    if (owner == p + 1) owner = 0;
}

static void port(u8 k) {
    u8 l = k | (u8)(resets << 2);
    if (fast & (u8)(k + 1)) l += 2;     /* (|= would be a set1) */
    CTRL = l;
}

/* Both ports' frames first, so that they come evenly */
static void frame(u8 k) {
    port(k);
    if (live & (u8)(k + 1)) { if (fast & (u8)(k + 1)) send((u8)sof, 3); else send(0, 0); }
}

static void run(void) {
    u8 l, m = p + 1;            /* (the port's bit in resets, too) */
    port(p);
    if (c.state == NONE) {
        l = STAT & (DP | DM);
        if (l != DP && l != DM) c.timer = 100;
        else if (c.timer) c.timer--;
        else if (!owner) {
            owner = m;
            c.fs = l == DP;
            resets |= m;
            c.timer = 20;
            c.state = RESET;
            LOG(0x60 | p, l)
        }
        return;
    }
    if (c.state == RESET) {
        if (resets & m) {
            if (--c.timer) return;
            resets &= ~m;
            c.timer = 30;
            c.err = c.ep = phase = addr = 0;
            c.xo = c.yo = c.ho = c.bo = 255;
            c.id = 0;
            c.b = c.s = 0;
            c.x = c.y = 0x7f;
            live |= m;
            if (c.fs) fast |= m; else fast &= ~m;
            mps = 8;
            cand = epo = 0;
            return;
        }
        if (c.timer == 1) c.state = DEVDESC;
    } else {
        l = STAT & (DP | DM);
        if (!l) { if (++c.gone > 2) drop(); return; }
        c.gone = 0;
    }
    if (c.timer) { c.timer--; return; }
    if (c.state == RESET) return;
    if (c.state != READY) {
        if (c.err == 255) { drop(); return; }
        c.err++;
        control();
        return;
    }
    c.timer = 7;
    if (c.fs) c.timer = 3;
    m = addr;                   /* (the other port may be at 0 still) */
    addr = 1;
    l = in(c.ep);
    addr = m;
    if (l == 0) { if (++c.err == 100) drop(); return; }
    c.err = 0;
    if (l == NAK || l == STALL) {
        /* A pad's state again every so often, if it only speaks of changes */
        if (c.type >= PAD) { if (++c.again > 3) { c.again = 0; tell(); } }
        return;
    }
    LOG(0x90, l)
    if (l == c.tog) return;
    c.tog = l;
    LOG(0xa2, d[2])
    LOG(0xa3, d[3])
    if (c.type >= PAD) { pad(); c.again = 0; }
    tell();
}

static void swap(void) {
    __data u8 *a = (__data u8 *)&c, *b = (__data u8 *)&o;
    u8 k, t;
    for (k = sizeof c; k; k--) {
        t = *a;
        *a++ = *b;
        *b++ = t;
    }
    p ^= 1;
}

void main(void) {
    sof[0] = SOF;
    sof[2] = 0x10;
    ack = ACK;
    c.timer = o.timer = 100;
    for (;;) {
        while (!(STAT & TICK));
        STAT = 0;
        frame(0);
        frame(1);
        run();
        swap();
        run();
        swap();
        /* (3 and 4 are both pads) */
        v = o.type;
        if (v > PAD) v = PAD;
        v <<= 2;
        i = c.type;
        if (i > PAD) i = PAD;
        v |= i;
        TYP = v;
    }
}
