; The test program, at 8000: started by a snapshot (8000) it compares all registers with
; what sim/files.py gave them, from a tape (8003) not. The border says what came of it:
; green good, red not. Then a picture of all colours, a tone from the sound chip, and a
; white border while Space is down.
        .module test
        .area   CODE (ABS)
        .org    0x8000
        jp      snap
        ld      a, #4
        jr      paint
snap:   ld      (0x9100), sp
        ld      sp, #0x9100
        push    af
        push    bc
        push    de
        push    hl
        push    ix
        push    iy
        ex      af, af'
        exx
        push    af
        push    bc
        push    de
        push    hl
        ld      a, i
        push    af              ; I, and P: interrupts are on
        ld      hl, #0x90ea
        ld      de, #want
        ld      b, #24
        res     7, (hl)         ; (S, Z, 5 and 3 from I)
        ld      a, (hl)
        and     #4
        ld      (hl), a
1$:     ld      a, (de)
        cp      (hl)
        ld      a, #2
        jr      nz, paint
        inc     hl
        inc     de
        djnz    1$
        ld      a, #4
paint:  ld      (0x9200), a
        out     (0xfe), a
        ld      hl, #0x4000
2$:     ld      a, l
        xor     h
        ld      (hl), a
        inc     hl
        ld      a, h
        cp      #0x58
        jr      nz, 2$
3$:     ld      a, l
        and     #0x7f
        ld      (hl), a
        inc     hl
        ld      a, h
        cp      #0x5b
        jr      nz, 3$
        ld      hl, #psg
        ld      d, #0
4$:     ld      bc, #0xfffd
        out     (c), d
        ld      b, #0xbf
        ld      a, (hl)
        out     (c), a
        inc     hl
        inc     d
        ld      a, d
        cp      #11
        jr      nz, 4$
5$:     ei
        halt
        ld      bc, #0x7ffe
        in      a, (c)
        rrca
        ld      a, (0x9200)
        jr      c, 6$
        ld      a, #7
6$:     out     (0xfe), a
        jr      5$
psg:    .db     250, 0, 125, 0, 60, 0, 0, 0x38, 15, 13, 11
; F I, HL' DE' BC' AF', IY IX, HL DE BC AF, SP
want:   .dw     0x3f04, 0x1122, 0x3344, 0x5566, 0x7788, 0x5c3a, 0x99aa, 0xbbcc, 0xddee, 0x0f1e, 0x2d3c, 0x7ff0
