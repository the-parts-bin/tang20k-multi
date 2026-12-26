// A small DOS for the 1541 of this core, for when there is no ROM of Commodore's: it finds
// files by name (*, ?, 0:), lists the directory ($), sends the status (channel 15) and lets the
// computer read one file at a time, all through the KERNAL's own serial bus routines. It
// doesn't write, and knows none of the tricks (block commands, M-W, M-E) of fast loaders.
// Its own work, from the serial bus's and the disks' published descriptions.

typedef unsigned char u8;
typedef unsigned int u16;

#define BUS (*(volatile u8 *)0x1800)    // 0 DATA in, 1 DATA out, 2 CLK in, 3 CLK out, 4 ATN's answer, 7 ATN: 1 is low
#define DISK (*(volatile u8 *)0x1c00)   // 0, 1 the head's motor, 2 the disk's, 3 the light, 7 no sync mark
#define ATN (BUS & 0x80)

enum { D_IN = 1, D = 2, C_IN = 4, C = 8, ANSWER = 16 };

__zp u8 rx, eoi, bits, want;            // want: bit 7 as ATN is while a byte comes in
__zp u8 tx, last, lost, keep, keep2;

u8 raw[325];                            // of the disk, in its code
u8 sec[260];                            // 7, the sector's 256 bytes, their sum
u8 name[42], name_len;
u8 text[40];                            // a line of the directory, or the status
u8 head;                                // half tracks
u8 listen, talk, chan, op;
u8 *from;                               // what comes next, ..
u8 left;                                // .. how much of it (0: 256) ..
enum { NOTHING, FILE, DIR, DIR_END, TEXT } kind;    // .. and after it
u8 at_t, at_s, at_e;
u8 error;

static const u8 nibble[32] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 8, 0, 1, 0, 12, 4, 5, 0, 0, 2, 3, 0, 15, 6, 7, 0, 9, 10, 11, 0, 13, 14, 0
};

// ---------------------------------------------------------------------------
// Bytes on the bus. (The compiler takes it that assembler leaves the registers as they are, but for
// what a function returns.)

static void wait60(void) __naked
{
    __asm
        pha
        txa
        pha
        ldx #8
    1$: dex
        bne 1$
        pla
        tax
        pla
        rts
    __endasm;
}

// The eight bits of rx; 0 if they came
static u8 eight(void) __naked
{
    __asm
        stx *_keep
        lda #8
        sta *_bits
    1$: ldx #0
    2$: dex                 ; CLK goes high: DATA is valid
        beq 9$
        lda 0x1800
        lsr a               ; (DATA, in the same moment)
        and #0x02
        bne 2$
        ror *_rx
        ldx #0
    3$: dex
        beq 9$
        lda 0x1800
        and #0x04
        beq 3$
        dec *_bits
        bne 1$
        lda *_rx            ; low is 0, but reads as 1
        eor #0xff
        sta *_rx
        ldx *_keep
        lda #0
        rts
    9$: ldx *_keep
        lda #1
        rts
    __endasm;
}

// tx, with CLK low before and after
static void send_eight(void) __naked
{
    __asm
        pha
        stx *_keep
        lda #8
        sta *_bits
    1$: lda 0x1800
        and #0xfd
        lsr *_tx
        bcs 2$
        ora #0x02
    2$: sta 0x1800
        ldx #14             ; the KERNAL may take 62 us to see CLK low: the picture
    3$: dex                 ; stops it for 43 of them
        bne 3$
        and #0xf7
        sta 0x1800
        ldx #13
    4$: dex
        bne 4$
        ora #0x08
        and #0xfd
        sta 0x1800
        dec *_bits
        bne 1$
        ldx *_keep
        pla
        rts
    __endasm;
}

// Into rx; 1 if ATN changed instead. DATA is low before and after.
static u8 get(void)
{
    u8 n = 0;
    while (BUS & C_IN)
        if ((BUS ^ want) & 0x80)
            return 1;
    BUS &= ~D;
    eoi = 0;
    while (!(BUS & C_IN)) {
        if ((BUS ^ want) & 0x80)
            return 1;
        if (!eoi && ++n == 12) {        // more than 200 us: this will be the last one
            eoi = 1;
            BUS |= D;
            wait60();
            wait60();
            BUS &= ~D;
        }
    }
    n = eight();
    BUS |= D;
    return n;
}

// b; 1 if it wasn't taken
static u8 put(u8 b)
{
    u8 n = 0;
    tx = b;
    BUS &= ~C;
    while (BUS & D_IN)
        if (ATN)
            return 1;
    if (last) {
        while (!(BUS & D_IN))
            if (ATN)
                return 1;
        while (BUS & D_IN)
            if (ATN)
                return 1;
    }
    BUS |= C;
    wait60();
    send_eight();
    while (!(BUS & D_IN))
        if (ATN || !++n)
            return 1;
    wait60();
    return 0;
}

// ---------------------------------------------------------------------------
// The disk

static void after_sync(void) __naked    // 325 bytes to raw
{
    __asm
        pha
        stx *_keep
        sty *_keep2
        ldx #0
        ldy #0
    1$: dex                 ; without a disk no mark comes
        bne 2$
        dey
        beq 9$
    2$: bit 0x1c00
        bmi 1$
        lda 0x1c01
        clv
        ldy #0
    3$: bvc 3$
        clv
        lda 0x1c01
        sta _raw,y
        iny
        bne 3$
    4$: bvc 4$
        clv
        lda 0x1c01
        sta _raw+256,y
        iny
        cpy #69
        bne 4$
        jmp 8$
    9$: inc *_lost
    8$: ldy *_keep2
        ldx *_keep
        pla
        rts
    __endasm;
}

static void header(void) __naked        // 10
{
    __asm
        pha
        stx *_keep
        sty *_keep2
        ldx #0
        ldy #0
    1$: dex
        bne 2$
        dey
        beq 9$
    2$: bit 0x1c00
        bmi 1$
        lda 0x1c01
        clv
        ldy #0
    3$: bvc 3$
        clv
        lda 0x1c01
        sta _raw,y
        iny
        cpy #10
        bne 3$
        jmp 8$
    9$: inc *_lost
    8$: ldy *_keep2
        ldx *_keep
        pla
        rts
    __endasm;
}

static void decode(u8 groups)
{
    u8 *r = raw, *s = sec;
    u8 a, b;
    do {
        a = r[0];
        b = r[1];
        s[0] = nibble[a >> 3] << 4 | nibble[(u8)((a & 7) << 2) | b >> 6];
        a = r[2];
        s[1] = nibble[b >> 1 & 31] << 4 | nibble[(u8)((b & 1) << 4) | a >> 4];
        b = r[3];
        s[2] = nibble[(u8)((a & 15) << 1) | b >> 7] << 4 | nibble[b >> 2 & 31];
        a = r[4];
        s[3] = nibble[(u8)((b & 3) << 3) | a >> 5] << 4 | nibble[a & 31];
        r += 5;
        s += 4;
    } while (--groups);
}

static void step(u8 by)                 // 1 or 3: inwards or outwards
{
    u8 i;
    DISK = DISK & 0xfc | (DISK + by) & 3;
    for (i = 0; i < 40; i++)
        wait60();
}

// Sector s of track t to sec[1] and so on; 1 if it can't be read
static u8 read(u8 t, u8 s)
{
    static const u8 code[16] = { 10, 11, 18, 19, 14, 15, 22, 23, 9, 25, 26, 27, 13, 29, 30, 21 };
    u8 tries, i, sum, a, b, c, to = (u8)(t - 1) << 1;
    if (!t || t > 40)
        return 1;
    DISK |= 0x0c;
    // The header is compared in the disk's code: the data are 385 us behind it
    i = code[t >> 4];
    sum = code[s >> 4];
    a = sum >> 1;
    b = (u8)(sum << 7) | code[s & 15] << 2 | i >> 3;
    c = (u8)(i << 5) | code[t & 15];
    for (tries = 1; tries < 90; tries++) {
        while (head != to) {
            step(head < to ? 1 : 3);
            head += head < to ? 1 : 0xff;
        }
        lost = 0;
        header();
        if (raw[4] == c && raw[3] == b && (raw[2] & 15) == a && raw[0] == 0x52) {
            after_sync();
            if (lost)
                break;
            decode(65);
            sum = 0;
            i = 0;
            do
                sum ^= sec[1 + i];
            while (++i);
            if (sec[0] == 7 && sum == sec[257]) {
                DISK &= ~8;
                return 0;
            }
        } else if (lost)
            break;
        else if (!(tries & 31)) {       // is this the track at all?
            decode(2);
            if (sec[0] == 8 && !(u8)(sec[1] ^ sec[2] ^ sec[3] ^ sec[4] ^ sec[5]))
                head = (u8)(sec[3] - 1) << 1;
        }
    }
    DISK &= ~8;
    return 1;
}

// ---------------------------------------------------------------------------
// Files

static void say(u8 n)
{
    static const char *const said[] = {
        "00, OK,00,00\r", "62,FILE NOT FOUND,00,00\r", "21,READ ERROR,00,00\r", "26,WRITE PROTECT ON,00,00\r",
        "73,TANG20K DOS,00,00\r", "31,SYNTAX ERROR,00,00\r"
    };
    const char *p = said[n];
    error = n;
    for (left = 0; p[left]; left++)
        text[left] = p[left];
    from = text;
    kind = TEXT;
}

// The next used entry of the directory; 0: no more
static u8 *entry(void)
{
    u8 *p;
    for (;;) {
        if (at_e == 8) {
            if (!at_t || read(at_t, at_s))
                return 0;
            at_t = sec[1];
            at_s = sec[2];
            at_e = 0;
        }
        p = sec + 1 + (u8)(at_e << 5);
        at_e++;
        if (p[2])
            return p;
    }
}

static void first_entry(void)
{
    at_t = 18;
    at_s = 1;
    at_e = 8;
}

static u8 fits(const u8 *n, const u8 *p, u8 len)    // a name on the disk, a pattern
{
    u8 i;
    for (i = 0; i < 16; i++) {
        if (i == len)
            return n[i] == 0xa0;
        if (p[i] == '*')
            return 1;
        if (n[i] != p[i] && (p[i] != '?' || n[i] == 0xa0))
            return 0;
    }
    return len == 16;
}

static void sector(void)                // the file's next one
{
    if (!at_t || read(at_t, at_s)) {
        if (at_t)
            error = 2;
        kind = NOTHING;
        return;
    }
    at_t = sec[1];
    at_s = sec[2];
    from = sec + 3;
    left = at_t ? 254 : at_s - 1;
    kind = FILE;
}

static void line(u16 number)            // begins one of the directory
{
    text[0] = text[1] = 1;
    text[2] = number;
    text[3] = number >> 8;
    from = text;
}

static void quoted(u8 i, const u8 *n)
{
    u8 k, open = 1;
    text[i++] = '"';
    for (k = 0; k < 16; k++) {
        if (n[k] == 0xa0 && open) {
            open = 0;
            text[i++] = '"';
        }
        text[i++] = n[k] == 0xa0 ? ' ' : n[k];
    }
    if (open)
        text[i] = '"';
    else
        text[i] = ' ';
}

static void dir_line(void)
{
    static const u8 types[] = "DELSEQPRGUSRREL";
    u8 i, k, *p = entry();
    u16 n;
    if (!p) {
        static const u8 end[] = "BLOCKS FREE.";
        n = 0;
        if (!read(18, 0))
            for (i = 1; i < 36; i++)
                if (i != 18)
                    n += sec[1 + (u8)(i << 2)];
        line(n);
        for (i = 0; i < 12; i++)
            text[4 + i] = end[i];
        text[16] = text[17] = text[18] = 0;
        left = 19;
        kind = TEXT;
        return;
    }
    n = p[30] | (u16)p[31] << 8;
    line(n);
    i = 4;
    if (n < 100)
        text[i++] = ' ';
    if (n < 10)
        text[i++] = ' ';
    text[i++] = ' ';
    quoted(i, p + 5);
    i += 18;
    text[i++] = p[2] & 0x80 ? ' ' : '*';
    k = (p[2] & 7) * 3;
    text[i++] = types[k];
    text[i++] = types[k + 1];
    text[i++] = types[k + 2];
    text[i++] = p[2] & 0x40 ? '<' : ' ';
    text[i++] = 0;
    left = i;
    kind = DIR;
}

static void command(void)               // I and U do what they say, the rest nothing
{
    while (name_len && name[name_len - 1] == '\r')
        name_len--;
    if (name_len)
        say(name[0] == 'I' ? 0 : name[0] == 'U' ? 4 : 5);
}

static void open(void)
{
    u8 i, k, *p;
    if (chan == 15) {
        say(error);
        command();
        return;
    }
    kind = NOTHING;
    k = 0;
    if (name_len && name[0] == '$') {
        if (read(18, 0)) {
            error = 2;
            return;
        }
        line(0);
        // (it begins with an address)
        for (i = 4; i; i--)
            text[i + 1] = text[i - 1];
        text[0] = 1;
        text[1] = 4;
        text[6] = 0x12;
        quoted(7, sec + 1 + 144);
        for (i = 0; i < 5; i++)
            text[26 + i] = sec[1 + 162 + i] == 0xa0 ? ' ' : sec[1 + 162 + i];
        text[25] = ' ';
        text[31] = 0;
        left = 32;
        kind = DIR;
        first_entry();
        return;
    }
    for (i = 0; i < name_len; i++)
        if (name[i] == ':')
            k = i + 1;
    for (i = k; i < name_len; i++)
        if (name[i] == ',') {
            if (chan == 1 || i + 2 < name_len && name[name_len - 1] == 'W') {
                error = 3;
                return;
            }
            name_len = i;
        }
    if (chan == 1) {                    // SAVE
        error = 3;
        return;
    }
    first_entry();
    while ((p = entry()) != 0)
        if ((chan || (p[2] & 7) == 2) && fits(p + 5, name + k, name_len - k)) {      // (LOAD: programs only)
            at_t = p[3];
            at_s = p[4];
            error = 0;
            sector();
            return;
        }
    error = 1;
}

static void send(void)
{
    if (chan == 15 && kind != TEXT)
        say(error);
    if (kind == NOTHING) {              // the computer gives up when no byte comes
        BUS &= ~C;
        return;
    }
    for (;;) {
        last = left == 1 && (kind == TEXT || (kind == FILE && !at_t));
        if (put(*from))
            return;                     // (once more, the next time)
        from++;
        if (--left)
            continue;
        if (last) {
            kind = NOTHING;
            if (chan == 15)
                error = 0;
            BUS &= ~C;
            return;
        }
        if (kind == FILE)
            sector();
        else
            dir_line();
        if (kind == NOTHING) {
            BUS &= ~C;
            return;
        }
    }
}

// ---------------------------------------------------------------------------

static void attention(void)
{
    want = 0x80;
    BUS = ANSWER | D;
    while (!get()) {
        switch (rx & 0xe0) {
        case 0x20:
            listen = rx == 0x28;
            break;
        case 0x40:
            talk = rx == 0x48;
            break;
        default:
            if (listen || talk) {
                op = rx & 0xf0;
                chan = rx & 15;
            }
        }
    }
    want = 0;
    if (listen) {
        BUS = D;
        if (op == 0xe0) {
            if (chan != 15)
                kind = NOTHING;
        } else {
            name_len = 0;
            while (!get())
                if (name_len < 41)
                    name[name_len++] = rx;
            if (op == 0xf0)
                open();
            else if (chan == 15)
                command();
            else
                error = 3;
        }
        if (!ATN)
            BUS = 0;
    } else if (talk) {
        BUS = 0;
        while (BUS & C_IN)
            if (ATN)
                return;
        BUS = C;
        send();
        if (!ATN)
            BUS = 0;
    } else
        BUS = 0;
}

void main(void)
{
    BUS = 0;
    *(volatile u8 *)0x1802 = 0x1a;
    DISK = 0x60;
    *(volatile u8 *)0x1c02 = 0x6f;
    *(volatile u8 *)0x1c03 = 0;
    *(volatile u8 *)0x1c0c = 0xee;      // read, and tell the CPU of each byte
    head = 34;
    error = 4;
    for (;;)
        if (ATN)
            attention();
}
