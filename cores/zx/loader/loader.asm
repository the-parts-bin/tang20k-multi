; What a Spectrum doesn't have: a program in a ROM of its own over 0000-3fff (2 KB,
; again and again; its last 256 bytes are RAM), which puts snapshots into the
; machine and plays tapes to the ROM's loading routine. machine.sv brings it in
;  - after a reset,
;  - when the ROM's LD-BYTES (0556) or KEY-INPUT (10a8) is about to run,
;    once it has asked for that,
; and takes it away after a jump from GONE.
;
; Assembled by make -C cores/zx loader (sdcc's sdasz80); loader.hex is the result.

        .module loader
        .area   CODE (ABS)

; The file, a byte at a time
DATA    .equ    0x71            ; the byte at the place, which moves on
PLACE0  .equ    0x73            ; the place (24 bits)
PLACE1  .equ    0x75
PLACE2  .equ    0x77
SECT0   .equ    0x79            ; how many sectors of 512 bytes there are
SECT1   .equ    0x7b
MODE    .equ    0x7d            ; write: bit 0 a 128, bit 1 catch LD-BYTES, bit 2 catch KEY-INPUT
                                ; read: bit 0 the user wants a 128

        .org    0x0000
        di
        ld      sp, #STACK
        jp      start

; KEY-INPUT: the next key of LOAD ""
        .org    0x00a8          ; (10a8)
        di                      ; (an interrupt would find the loader at 0038)
        jp      keys

start:  xor     a
        out     (0xfe), a
        ld      (tape), a
        ld      (tape+1), a
        ld      (tape+2), a
        ld      (keyno), a
        out     (MODE), a
        ld      (mode), a
        ld      (banks), a
        ld      (id), a
        ld      (tzx), a
        in      a, (SECT0)
        ld      l, a
        in      a, (SECT1)
        ld      h, a
        ld      (sects), hl
        or      l
        jp      z, basic
        call    rewind
        ld      hl, #head
        ld      b, #96
1$:     in      a, (DATA)
        ld      (hl), a
        inc     hl
        djnz    1$

        ; A tape: a header's block first, or TZX's signature
        ld      hl, (head)
        ld      de, #19
        or      a
        sbc     hl, de
        jr      nz, 2$
        ld      a, (head+2)
        or      a
        jr      z, istape
2$:     ld      hl, (head)
        ld      de, #0x585a     ; "ZX"
        or      a
        sbc     hl, de
        jr      nz, 3$
        ld      hl, (head+2)
        ld      de, #0x6154     ; "Ta"
        or      a
        sbc     hl, de
        jr      nz, 3$
        ld      a, #10
        ld      (tape), a
        ld      a, #1
        ld      (tzx), a
        jr      tape2
3$:     ; A .sna by its size, 97 sectors (48K), 257 or 289, and sensible values for IM and border
        ld      a, (head+25)
        cp      #3
        jp      nc, z80
        ld      a, (head+26)
        cp      #8
        jp      nc, z80
        ld      hl, (sects)
        ld      de, #97
        or      a
        sbc     hl, de
        jp      z, sna
        ld      de, #257-97
        or      a
        sbc     hl, de
        jp      z, sna
        ld      de, #289-257
        or      a
        sbc     hl, de
        jp      z, sna
        jp      z80

istape:
tape2:  in      a, (MODE)
        and     #1
        jr      nz, 1$
        ld      a, #6           ; a 48, which gets LOAD "" typed
        jr      2$
1$:     ld      a, #3
2$:     ld      (mode), a
        out     (MODE), a
        jr      go

basic:  in      a, (MODE)
        and     #1
        ld      (mode), a
        out     (MODE), a
go:     ld      bc, #0x7ffd
        ld      a, (mode)
        and     #1
        ld      a, #0x10        ; a 48's ROM, but the 128's banks if a program asks for them
        jr      z, 1$
        xor     a
1$:     out     (c), a
        ld      hl, #0
        ld      sp, hl
        jp      leave

rewind: xor     a
        out     (PLACE0), a
        out     (PLACE1), a
        out     (PLACE2), a
        ret

; Out of here to HL. Only the stack pointer and A, HL are lost if not set after it
leave:  ld      (GONE+2), hl
        ld      a, #0xc3
        ld      (GONE+1), a
        ld      a, #0xf3        ; di
        ld      (GONE), a
        jp      GONE

; ---------------------------------------------------------------------------
; LOAD "" by hand

keys:   ld      (save_sp), sp
        ld      sp, #STACK
        push    hl
        push    de
        ld      a, (keyno)
        ld      e, a
        ld      d, #0
        inc     a
        ld      (keyno), a
        ld      hl, #typed
        add     hl, de
        ld      a, (hl)
        ld      (0x5c08), a     ; LAST-K
        set     5, 1(iy)        ; FLAGS: a new key
        ld      a, (keyno)
        cp      #4
        jr      nz, 1$
        ld      a, #2
        ld      (mode), a
        out     (MODE), a
1$:     pop     de
        pop     hl
        ld      sp, (save_sp)
        ; what stands there, from 10a8 on
        ld      a, #0xc3
        ld      (GONE+1), a
        ld      a, #0xfb        ; ei
        ld      (GONE), a
        push    hl
        ld      hl, #0x10ac
        ld      (GONE+2), hl
        pop     hl
        bit     3, 2(iy)
        jp      GONE
typed:  .db     0xef, 0x22, 0x22, 0x0d

; ---------------------------------------------------------------------------
; Snapshots

sna:    ; 27 bytes of registers, 5, 2, and the bank at c000; a 128's: PC, 7ffd, one byte, the other banks
        ld      a, #0x30
        ld      (page), a
        ld      a, (sects+1)
        or      a
        jr      z, 8$
        ld      (mode), a       ; (1)
        ld      a, #0x1b        ; 49179
        call    seek
        ld      a, #0xc0
        out     (PLACE1), a
        in      a, (DATA)
        ld      (head+94), a
        in      a, (DATA)
        ld      (head+95), a
        in      a, (DATA)
        ld      (page), a
8$:     ld      a, (page)
        and     #7
        or      #0x10
        call    bank
        ld      a, #27
        call    seek
        ld      hl, #0x4000
        ld      bc, #0xc000
        call    copy
        ; into the layout of a .z80's header
        ld      hl, #snamap
        ld      de, #head       ; (from) by the table's (to)
        ld      b, #27
1$:     ld      c, (hl)
        inc     hl
        push    hl
        ld      a, (de)
        inc     de
        ld      l, c
        ld      h, #>regs
        ld      (hl), a
        pop     hl
        djnz    1$
        ld      a, (regs+29)    ; IFF2 is bit 2
        rrca
        rrca
        and     #1
        ld      (regs+27), a
        ld      a, (regs+12)    ; border
        and     #7
        add     a, a
        ld      l, a
        ld      a, (regs+11)    ; and R's bit 7
        rlca
        and     #1
        or      l
        ld      (regs+12), a
        ld      a, (mode)
        or      a
        jr      nz, 2$
        ; 48K: PC is on the stack
        ld      hl, (regs+8)
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        inc     hl
        ld      (regs+8), hl
        ld      (regs+6), de
        jp      restore
2$:     ld      hl, (head+94)
        ld      (regs+6), hl
        ld      b, #4           ; (past what was read before)
4$:     in      a, (DATA)
        djnz    4$
5$:     ; the others in order, without 5, 2 and that one
        ld      e, #0
6$:     ld      a, e
        cp      #5
        jr      z, 7$
        cp      #2
        jr      z, 7$
        ld      a, (page)
        and     #7
        cp      e
        jr      z, 7$
        ld      a, e
        or      #0x10
        push    de
        call    bank
        ld      hl, #0xc000
        ld      bc, #0x4000
        call    copy
        pop     de
7$:     inc     e
        ld      a, e
        cp      #8
        jr      nz, 6$
        jp      restore

; .sna's bytes: I HL' DE' BC' AF' HL DE BC IY IX IFF R AF SP IM border
snamap: .db     10, 19, 20, 17, 18, 15, 16, 22, 21, 4, 5, 13, 14, 2, 3
        .db     23, 24, 25, 26, 29, 11, 1, 0, 8, 9, 30, 12

bank:   ld      bc, #0x7ffd
        out     (c), a
        ret
seek:   out     (PLACE0), a     ; (below 256)
        xor     a
        out     (PLACE1), a
        out     (PLACE2), a
        ret
copy:   ld      d, b            ; BC bytes to HL, C being 0
        ld      bc, #DATA
1$:     inir
        dec     d
        jr      nz, 1$
        ret

; ---------------------------------------------------------------------------
; .z80, all three versions

z80:    ld      hl, #head
        ld      de, #regs
        ld      bc, #30
        ldir
        ld      a, (regs+12)
        inc     a               ; (255 means 1)
        jr      nz, 1$
        inc     a
        ld      (regs+12), a
1$:     ld      a, (regs+29)
        and     #3
        ld      (regs+30), a
        ld      a, #0x30
        ld      (page), a
        ld      hl, (regs+6)
        ld      a, h
        or      l
        jr      z, 4$
        ; Version 1: 48K in one piece
        ld      a, #0x10
        call    bank
        ld      a, #30
        call    seek
        ld      hl, #0x4000
        ld      a, (regs+12)
        bit     5, a
        jr      nz, 2$
        ld      bc, #0xc000
        call    copy
        jp      restore
2$:     ld      de, #0xc000
        call    unpack
        jp      restore
        ; Versions 2 and 3
4$:     ld      hl, (head+32)
        ld      (regs+6), hl
        ld      a, (head+34)
        ld      b, a
        ld      a, (head+30)
        cp      #23
        ld      a, b
        jr      nz, 5$
        cp      #3              ; version 2: 3 and more are 128s
        jr      6$
5$:     cp      #4
6$:     jr      c, 7$
        ld      a, #1
        ld      (mode), a
        ld      a, (head+35)
        ld      (page), a
7$:     ld      a, (head+30)
        add     a, #32
        call    seek
8$:     in      a, (DATA)       ; a block: its length, its page
        ld      c, a
        in      a, (DATA)
        ld      b, a
        or      c
        jr      z, 12$
        in      a, (DATA)
        push    bc
        ld      hl, #mode
        bit     0, (hl)
        jr      nz, 10$
        ld      b, #0           ; a 48's: 4 is 8000, 5 c000, 8 4000
        cp      #5
        jr      z, 11$
        ld      b, #2
        cp      #4
        jr      z, 11$
        ld      b, #5
        cp      #8
        jr      z, 11$
        pop     bc
        jr      12$
10$:    sub     #3
        ld      b, a
        cp      #8
        jr      c, 11$
        pop     bc
        jr      12$
11$:    ld      a, b
        or      #0x10
        call    bank
        pop     bc
        ld      hl, #0xc000
        ld      a, b
        and     c
        inc     a
        jr      z, 9$
        ld      de, #0x4000
        call    unpack
        jr      13$
9$:     ld      bc, #0x4000
        call    copy
13$:    ld      a, (banks)      ; (no more than there can be: what follows the file is anything)
        inc     a
        ld      (banks), a
        ld      b, a
        ld      a, (mode)
        and     #1
        ld      a, #3
        jr      z, 14$
        ld      a, #8
14$:    cp      b
        jr      nz, 8$
12$:    ; The sound chip
        ld      a, (mode)
        and     #1
        jp      z, restore
        ld      hl, #head+39
        ld      d, #0
15$:    ld      bc, #0xfffd
        out     (c), d
        ld      b, #0xbf
        ld      a, (hl)
        out     (c), a
        inc     hl
        inc     d
        ld      a, d
        cp      #16
        jr      nz, 15$
        ld      a, (head+38)
        ld      b, #0xff
        out     (c), a
        jp      restore

; DE bytes to HL, packed: ED ED n b is n times b
unpack: in      a, (DATA)
        cp      #0xed
        jr      nz, 3$
        in      a, (DATA)
        cp      #0xed
        jr      z, 1$
        ld      (hl), #0xed
        inc     hl
        dec     de
        ld      b, a            ; (one ED: the byte after it is never the start of a run)
        ld      a, d
        or      e
        ret     z
        ld      a, b
        jr      3$
1$:     in      a, (DATA)
        ld      b, a
        in      a, (DATA)
        ld      c, a
        ld      a, b
        or      a
        ret     z
2$:     ld      (hl), c
        inc     hl
        dec     de
        ld      a, d
        or      e
        ret     z
        djnz    2$
        jr      unpack
3$:     ld      (hl), a
        inc     hl
        dec     de
        ld      a, d
        or      e
        jr      nz, unpack
        ret

; All registers as regs has them, in a .z80's order: A F BC HL PC SP I R flags DE
; BC' DE' HL' A' F' IY IX IFF, and at 30 the interrupt mode
restore:
        ld      hl, (regs+6)
        ld      (GONE+2), hl
        ld      a, #0xc3        ; jp
        ld      (GONE+1), a
        ld      a, (regs+27)
        or      a
        ld      a, #0xf3        ; di
        jr      z, 1$
        ld      a, #0xfb        ; ei
1$:     ld      (GONE), a
        ld      a, (regs+30)
        im      0
        or      a
        jr      z, 2$
        im      1
        dec     a
        jr      z, 2$
        im      2
2$:     ld      a, (mode)
        out     (MODE), a
        ld      a, (page)
        call    bank
        ld      a, (regs+12)
        rrca
        and     #7
        out     (0xfe), a
        ld      a, (regs+10)
        ld      i, a
        ld      bc, (regs+15)
        ld      de, (regs+17)
        ld      hl, (regs+19)
        exx
        ld      a, (regs+21)
        ld      h, a
        ld      a, (regs+22)
        ld      l, a
        push    hl
        pop     af
        ex      af, af'
        ld      iy, (regs+23)
        ld      ix, (regs+25)
        ld      bc, (regs+2)
        ld      de, (regs+13)
        ld      a, (regs+0)
        ld      h, a
        ld      a, (regs+1)
        ld      l, a
        push    hl
        ld      a, (regs+12)
        rrca
        ld      a, (regs+11)
        rla
        rrca
        ld      r, a
        ld      hl, (regs+4)
        pop     af
        ld      sp, (regs+8)
        jp      GONE

; TZX: past everything that isn't data for the ROM's routine; tape is then at its
; length. Turbo blocks (11) count too, loaders of their own (pulses, 14) don't.
skip:   call    here
        call    ended
        ret     nc
        in      a, (DATA)
        ld      (id), a
        ld      e, #2+1         ; 10: after the pause
        cp      #0x10
        jr      z, 8$
        ld      e, #0x0f+1
        cp      #0x11
        jr      z, 8$
        ld      hl, #kinds
        ld      b, a
1$:     ld      a, (hl)
        inc     hl
        cp      b
        jr      z, 2$
        inc     a
        jr      z, 2$           ; (the last one, for all others)
        inc     hl
        jr      1$
2$:     ld      a, (hl)         ; low five bits: bytes to the length; high: how it is meant
        ld      c, a
        and     #0x1f
        ld      e, a
        inc     e               ; and the id
        call    forth
        ld      a, c
        and     #0xe0
        jr      z, skip
        call    here
        in      a, (DATA)
        ld      l, a
        ld      h, #0
        ld      e, #1
        ld      a, c
        rlca
        rlca
        rlca
        and     #7
        dec     a
        jr      z, 6$           ; 1: a byte
        dec     a
        jr      z, 5$           ; 2: a byte, of words
        dec     a
        jr      z, 4$           ; 3: a byte, of threes
        push    af
        in      a, (DATA)
        ld      h, a
        ld      e, #2
        pop     af
        dec     a
        jr      z, 6$           ; 4: a word
        dec     a
        jr      z, 5$           ; 5: a word, of words
        ld      e, a            ; 6: three bytes, 7: four
        inc     e
        inc     e
        in      a, (DATA)
        ld      d, a
        ld      a, (tape+2)
        add     a, d
        ld      (tape+2), a
        jr      6$
4$:     ld      c, l
        ld      b, h
        add     hl, hl
        add     hl, bc
        jr      6$
5$:     add     hl, hl
6$:     push    hl
        call    forth
        pop     de
        call    far
        jr      skip
8$:     ; (falls into forth)
forth:  ld      d, #0
far:    ld      hl, (tape)
        add     hl, de
        ld      (tape), hl
        ret     nc
        jp      over
kinds:  .db     0x12, 4, 0x13, 0x40, 0x14, 0xc7, 0x15, 0xc5, 0x18, 0xe0, 0x19, 0xe0
        .db     0x20, 2, 0x21, 0x20, 0x22, 0, 0x23, 2, 0x24, 2, 0x25, 0, 0x26, 0xa0, 0x27, 0
        .db     0x28, 0x80, 0x2a, 4, 0x2b, 5, 0x30, 0x20, 0x31, 0x21, 0x32, 0x80, 0x33, 0x60
        .db     0x35, 0xf0, 0x5a, 9, 0xff, 0xe0

; ---------------------------------------------------------------------------
; LD-BYTES: A the block's first byte, carry for loading (else verifying: taken for
; good), DE bytes to IX. Carry on return: well done.

        .org    0x0556
        di                      ; (as the ROM does)
        jp      ldbyte

ldbyte: ld      (save_sp), sp
        ld      sp, #STACK
        ld      (want), a
        sbc     a, a
        ld      (loads), a
        push    de
        ld      a, (tzx)
        or      a
        call    nz, skip        ; to a block with data
        call    here
        call    ended
        jr      nc, 1$
        in      a, (DATA)
        ld      c, a
        in      a, (DATA)
        ld      b, a            ; BC: its length, with the first and the check byte
        or      c
        jr      nz, 2$
1$:     xor     a               ; the tape is over: from the start again
        ld      (tape+1), a
        ld      (tape+2), a
        ld      a, (tzx)
        or      a
        jr      z, 3$
        ld      a, #10
3$:     ld      (tape), a
        pop     de
        jr      bad
2$:     ld      hl, (tape)
        ld      de, #2
        add     hl, de
        call    c, over
        add     hl, bc
        ld      (tape), hl
        call    c, over
        ld      a, (id)
        cp      #0x11
        jr      nz, 4$
        in      a, (DATA)       ; (a third byte of length)
        ld      hl, (tape)
        inc     hl
        ld      (tape), hl
4$:     dec     bc
        dec     bc
        in      a, (DATA)
        ld      hl, #want
        cp      (hl)
        pop     de
        jr      nz, bad
        push    ix
        pop     hl
        ld      a, (loads)
        or      a
        jr      z, 7$
5$:     ld      a, d
        or      e
        jr      z, 6$
        ld      a, b
        or      c
        jr      z, 6$
        in      a, (DATA)
        ld      (hl), a
        inc     hl
        dec     de
        dec     bc
        jr      5$
7$:     add     hl, de
        ld      de, #0
6$:     push    hl
        pop     ix
        ld      a, d
        or      e
        jr      nz, bad         ; shorter than that
        ld      c, #1
        jr      out
bad:    ld      c, #0
out:    ld      hl, #0x053f     ; the ROM's end of loading, with BREAK
        ld      (GONE+2), hl
        ld      a, #0xc3
        ld      (GONE+1), a
        xor     a
        ld      (GONE), a
        rr      c               ; the carry
        ld      a, #0
        ld      sp, (save_sp)
        jp      GONE

over:   push    hl
        ld      hl, #tape+2
        inc     (hl)
        pop     hl
        ret
here:   ld      a, (tape)
        out     (PLACE0), a
        ld      a, (tape+1)
        out     (PLACE1), a
        ld      a, (tape+2)
        out     (PLACE2), a
        ret
ended:  ld      hl, (tape+1)    ; carry: the place is within the file
        srl     h
        rr      l
        ld      de, (sects)
        or      a
        sbc     hl, de
        ret

; ---------------------------------------------------------------------------
; RAM

        .org    0x0700
regs:   .ds     32
head:   .ds     96
sects:  .ds     2
tape:   .ds     3               ; the next block's place
tzx:    .ds     1
id:     .ds     1
keyno:  .ds     1
mode:   .ds     1
page:   .ds     1
banks:  .ds     1
want:   .ds     1
loads:  .ds     1
save_sp: .ds    2
STACK   .equ    0x07f0
GONE    .equ    0x07f8          ; an instruction, and at 07f9 the jump (machine.sv knows the place)
