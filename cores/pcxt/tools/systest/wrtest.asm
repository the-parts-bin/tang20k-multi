; A boot sector that tests memory writes the way FreeDOS's string functions'
; exit does them: the two words of a 32-bit SDRAM word written one after
; the other (the high one first), then read back. Loaded by the BIOS from
; the disk's first sector (in place of the MBR: sdwrite.py puts it on the
; card), it loads the rest of itself from sectors 1-7 and tests 10000h-
; 9FFFFh, every dword, in variants:
;
;   bit 0  primed: the dword read first (its line in the cache, so the
;          writes hit it)
;   bit 1  evicted: the line pushed out of the cache (a read 8 KB away,
;          the same index) before the read-back, which then comes from the
;          SDRAM
;   bit 2  low word written first
;
; Before each variant every word is set to a known value, so a lost write
; reads back as that. Prints, for each variant, the failures (FFFF: that
; many or more) and the first one's address, the words written and those
; read back, on the screen and out of port E9h (the board's USB serial
; port, 115200 baud). Then halts.
;
;   nasm -f bin -o wrtest.bin wrtest.asm
                cpu     186
                org     7C00h

start:          cli
                xor     ax, ax
                mov     ss, ax
                mov     sp, 7C00h
                mov     ds, ax
                mov     es, ax
                sti
                cld
                ; the rest: sectors 2-8 (CHS 0/0/2) to 7E00h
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

; ---- Output: the screen and port E9h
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
msg_load:       db      "wrtest: load failed", 13, 10, 0

                times   510 - ($ - $$) db 0
                dw      0AA55h

; ===========================================================================
hex4:           ; AX in hex
                push    cx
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
space:          push    ax
                mov     al, ' '
                call    putc
                pop     ax
                ret
crlf:           push    ax
                mov     al, 13
                call    putc
                mov     al, 10
                call    putc
                pop     ax
                ret

; The value a word holds before the test, and the two written, from the
; segment (ES) and the offset (DI)
%macro OLDV 0
                mov     ax, es
                xor     ax, di
                xor     ax, 0A55Ah
%endmacro

main:           mov     si, msg_hello
                call    puts
                xor     bp, bp                  ; the variant
.variant:       call    fill
                call    test
                call    report
                inc     bp
                cmp     bp, 8
                jb      .variant
                mov     si, msg_done
                call    puts
                jmp     $

; Every word of 10000h-9FFFFh to its old value
fill:           mov     dx, 1000h
.seg:           mov     es, dx
                xor     di, di
.w:             OLDV
                mov     [es:di], ax
                add     di, 2
                jnz     .w
                add     dx, 1000h
                cmp     dx, 0A000h
                jb      .seg
                ret

; The test of variant BP over 10000h-9FFFFh: failures in [fails], the
; first in [f_*]
test:           mov     word [fails], 0
                mov     dx, 1000h
.seg:           mov     es, dx
                xor     di, di
.d:             ; the words to write: lo at DI, hi at DI+2
                mov     ax, es
                add     ax, di
                mov     bx, ax
                not     bx                      ; hi
                rol     ax, 3                   ; lo
                test    bp, 1
                jz      .np
                mov     cx, [es:di]             ; primed
                mov     cx, [es:di+2]
.np:            test    bp, 4
                jnz     .lofirst
                mov     [es:di+2], bx
                mov     [es:di], ax
                jmp     .wrote
.lofirst:       mov     [es:di], ax
                mov     [es:di+2], bx
.wrote:         test    bp, 2
                jz      .ne
                push    es
                mov     cx, es
                xor     cx, 0200h               ; 8 KB away: the same index
                mov     es, cx
                mov     cx, [es:di]
                pop     es
.ne:            mov     cx, [es:di]
                mov     si, [es:di+2]
                cmp     cx, ax
                jne     .fail
                cmp     si, bx
                jne     .fail
.next:          add     di, 4
                jnz     .d
                add     dx, 1000h
                cmp     dx, 0A000h
                jb      .seg
                ret
.fail:          cmp     word [fails], 0
                jne     .count
                mov     [f_seg], es
                mov     [f_off], di
                mov     [f_lo], ax
                mov     [f_hi], bx
                mov     [f_rlo], cx
                mov     [f_rhi], si
.count:         cmp     word [fails], 0FFFFh
                je      .next
                inc     word [fails]
                jmp     .next

report:         mov     si, msg_var
                call    puts
                mov     ax, bp
                add     al, '0'
                call    putc
                mov     si, msg_fails
                call    puts
                mov     ax, [fails]
                call    hex4
                cmp     word [fails], 0
                je      .e
                mov     si, msg_first
                call    puts
                mov     ax, [f_seg]
                call    hex4
                mov     al, ':'
                call    putc
                mov     ax, [f_off]
                call    hex4
                mov     si, msg_wrote
                call    puts
                mov     ax, [f_hi]
                call    hex4
                call    space
                mov     ax, [f_lo]
                call    hex4
                mov     si, msg_read
                call    puts
                mov     ax, [f_rhi]
                call    hex4
                call    space
                mov     ax, [f_rlo]
                call    hex4
.e:             call    crlf
                ret

msg_hello:      db      13, 10, "wrtest: dword halves written in turn, 10000-9FFFF", 13, 10
                db      "variants: 1 primed, 2 evicted, 4 low word first", 13, 10, 0
msg_var:        db      "variant ", 0
msg_fails:      db      ": fails ", 0
msg_first:      db      ", first at ", 0
msg_wrote:      db      " wrote hi/lo ", 0
msg_read:       db      " read ", 0
msg_done:       db      "wrtest: done", 13, 10, 0

fails:          dw      0
f_seg:          dw      0
f_off:          dw      0
f_lo:           dw      0
f_hi:           dw      0
f_rlo:          dw      0
f_rhi:          dw      0

                times   4096 - ($ - $$) db 0
