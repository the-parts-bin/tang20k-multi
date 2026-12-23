; A boot sector test of the upper memory (CA000-EFFFF: the RAM past the
; ROMs, and the EMS page frame with its windows on the board's pages 0-3),
; for the board or the simulator (sdwrite.py or the sim's --sd, in place of
; the image's first 4 KB).
;
;   W  every word written with its own address (the linear word address's
;      low 16 bits, XOR the 64K block number times 1111h), all of them,
;      then all read back: bad cells, and two places that are one memory
;   B  the same with bytes, written high byte first, then each word read
;
; Each error prints the test, the address, the word expected and read (the
; first 16); each pass its number and error count. On the screen and out
; of port E9h.
;
;   nasm -f bin -o umbtest.bin umbtest.asm
                cpu     186
                org     7C00h

LO              equ     0CA00h
HI              equ     0F000h

start:          cli
                xor     ax, ax
                mov     ss, ax
                mov     sp, 7C00h
                mov     ds, ax
                mov     es, ax
                sti
                cld
                mov     ax, 0207h
                mov     cx, 0002h
                xor     dh, dh
                mov     bx, 7E00h
                int     13h
                jc      .bad
                jmp     main
.bad:           mov     si, msg_load
                call    puts
                jmp     $

putc:           push    ax
                push    bx
                out     0E9h, al
                mov     ah, 0Eh
                mov     bx, 0007h
                int     10h
                pop     bx
                pop     ax
                ret
puts:           lodsb
                test    al, al
                jz      .e
                call    putc
                jmp     puts
.e:             ret
msg_load:       db      "umbtest: load failed", 13, 10, 0

                times   510 - ($ - $$) db 0
                dw      0AA55h

; ===========================================================================
hex4:           push    cx
                mov     cx, 4
.l:             rol     ax, 4
                push    ax
                and     al, 0Fh
                add     al, '0'
                cmp     al, '9'
                jbe     .d
                add     al, 7
.d:             call    putc
                pop     ax
                loop    .l
                pop     cx
                ret
crlf:           push    ax
                mov     al, 13
                call    putc
                mov     al, 10
                call    putc
                pop     ax
                ret

; The word for ES:DI
pattern:        mov     ax, es
                shl     ax, 3
                mov     bx, di
                shr     bx, 1
                add     ax, bx
                mov     bx, es
                shr     bx, 12
                imul    bx, bx, 1111h
                xor     ax, bx
                ret

main:           mov     si, msg_hello
                call    puts
                ; the page frame's windows on pages 0-3
                mov     dx, 260h
                xor     al, al
.pg:            out     dx, al
                inc     dx
                inc     al
                cmp     al, 4
                jb      .pg

.pass:          mov     byte [test_ch], 'W'
                mov     dx, LO
.ws:            mov     es, dx
                xor     di, di
.ww:            call    pattern
                stosw
                cmp     di, 1000h
                jb      .ww
                add     dx, 100h
                cmp     dx, HI
                jb      .ws
                call    verify

                mov     byte [test_ch], 'B'
                mov     dx, LO
.bs:            mov     es, dx
                xor     di, di
.bw:            call    pattern
                not     ax
                mov     [es:di + 1], ah
                mov     [es:di], al
                add     di, 2
                cmp     di, 1000h
                jb      .bw
                add     dx, 100h
                cmp     dx, HI
                jb      .bs
                mov     byte [invert], 1
                call    verify
                mov     byte [invert], 0

                mov     si, msg_pass
                call    puts
                mov     ax, [pass]
                call    hex4
                mov     si, msg_errs
                call    puts
                mov     ax, [errs]
                call    hex4
                call    crlf
                inc     word [pass]
                jmp     .pass

verify:         mov     dx, LO
.s:             mov     es, dx
                xor     di, di
.w:             call    pattern
                cmp     byte [invert], 0
                je      .c
                not     ax
.c:             mov     cx, [es:di]
                cmp     cx, ax
                je      .ok
                inc     word [errs]
                cmp     word [errs], 16
                ja      .ok
                push    ax
                mov     al, [test_ch]
                call    putc
                mov     al, ' '
                call    putc
                mov     ax, es
                call    hex4
                mov     al, ':'
                call    putc
                mov     ax, di
                call    hex4
                mov     si, msg_want
                call    puts
                pop     ax
                call    hex4
                mov     si, msg_got
                call    puts
                mov     ax, cx
                call    hex4
                call    crlf
.ok:            add     di, 2
                cmp     di, 1000h
                jb      .w
                add     dx, 100h
                cmp     dx, HI
                jb      .s
                ret

msg_hello:      db      13, 10, "umbtest: CA000-EFFFF, words (W) and bytes (B)", 13, 10, 0
msg_pass:       db      "pass ", 0
msg_errs:       db      ": errors ", 0
msg_want:       db      " want ", 0
msg_got:        db      " got ", 0

test_ch:        db      0
invert:         db      0
pass:           dw      0
errs:           dw      0

                times   4096 - ($ - $$) db 0
