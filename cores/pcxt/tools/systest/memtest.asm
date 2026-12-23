; A boot sector memory test for the board (sdwrite.py puts it on the card in
; place of the MBR): the BIOS's kind of test, whole 16 KB blocks written
; and then verified, and block copies as a program loader makes them, over
; 10000h-9FFFFh, pass after pass. Loads the rest of itself from sectors
; 1-7.
;
; Tests, each over every 16 KB block of 10000h-9FFFFh:
;   F  fill with a word (REP STOSW), then verify (REPZ SCASW): the words
;      AA55h, 55AAh, 0000h, FFFFh, and the block's segment
;   C  fill the block with its offsets, copy it (REP MOVSW) to the block
;      after it, compare (REPZ CMPSW)
;
; Each error prints: the test, its address, the word expected, the word
; read, and the word read again after the line was pushed out of the cache
; (from the SDRAM). The first 16 errors are printed; then each pass prints
; its number and error count. On the screen and out of port E9h (the USB
; serial port, 115200 baud).
;
;   nasm -f bin -o memtest.bin memtest.asm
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
msg_load:       db      "memtest: load failed", 13, 10, 0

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

main:           mov     si, msg_hello
                call    puts
.pass:          mov     word [errs], 0
                mov     ax, 0AA55h
                call    fill_test
                mov     ax, 055AAh
                call    fill_test
                xor     ax, ax
                call    fill_test
                mov     ax, 0FFFFh
                call    fill_test
                mov     ax, -1                  ; (the segment)
                call    fill_test
                call    copy_test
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

; Fill every block with AX (-1: the block's segment), verify each
fill_test:      mov     [pat], ax
                mov     byte [test_ch], 'F'
                mov     dx, 1000h
.seg:           mov     es, dx
                mov     ax, [pat]
                cmp     ax, -1
                jne     .p
                mov     ax, dx
.p:             mov     [want], ax
                xor     di, di
                mov     cx, 2000h
                rep     stosw
                xor     di, di
                mov     cx, 2000h
.v:             repz    scasw
                je      .ok
                ; DI is past the word that differed
                push    cx
                push    di
                sub     di, 2
                mov     bx, [es:di]
                call    error
                pop     di
                pop     cx
                jcxz    .ok
                jmp     .v
.ok:            add     dx, 400h
                cmp     dx, 0A000h
                jb      .seg
                ret

; Each block filled with its offsets, copied to the next, and the copy
; checked: every word its offset
copy_test:      mov     byte [test_ch], 'C'
                mov     dx, 1000h
.seg:           mov     es, dx
                xor     di, di
                mov     cx, 2000h
.f:             mov     ax, di
                stosw
                loop    .f
                push    ds
                mov     ds, dx                  ; from DS:0 (this block)
                mov     ax, dx
                add     ax, 400h
                mov     es, ax                  ; to ES:0 (the next)
                xor     si, si
                xor     di, di
                mov     cx, 2000h
                rep     movsw
                pop     ds
                xor     di, di
.v:             mov     bx, [es:di]
                cmp     bx, di
                je      .n
                mov     [want], di
                call    error
.n:             add     di, 2
                cmp     di, 4000h
                jb      .v
                add     dx, 400h
                cmp     dx, 9C00h               ; (the last block has no next)
                jb      .seg
                ret

; An error at ES:DI: [want] expected, BX read. Reads it again with its line
; pushed out of the cache first.
error:          push    ax
                push    si
                inc     word [errs]
                jnz     .c
                dec     word [errs]
.c:             cmp     word [printed], 16
                jae     .e
                inc     word [printed]
                push    es
                mov     ax, es
                xor     ax, 0200h               ; 8 KB away: the same index
                mov     es, ax
                mov     ax, [es:di]
                pop     es
                mov     si, [es:di]             ; again, from the SDRAM
                mov     al, [test_ch]
                call    putc
                call    space
                mov     ax, es
                call    hex4
                mov     al, ':'
                call    putc
                mov     ax, di
                call    hex4
                push    si
                mov     si, msg_want
                call    puts
                pop     si
                mov     ax, [want]
                call    hex4
                push    si
                mov     si, msg_got
                call    puts
                pop     si
                mov     ax, bx
                call    hex4
                push    si
                mov     si, msg_again
                call    puts
                pop     si
                mov     ax, si
                call    hex4
                call    crlf
.e:             pop     si
                pop     ax
                ret

msg_hello:      db      13, 10, "memtest: 10000-9FFFF, 16 KB blocks: fills (F) and copies (C)", 13, 10, 0
msg_want:       db      " want ", 0
msg_got:        db      " got ", 0
msg_again:      db      " again ", 0
msg_pass:       db      "pass ", 0
msg_errs:       db      " errors ", 0

pass:           dw      0
errs:           dw      0
printed:        dw      0
pat:            dw      0
want:           dw      0
test_ch:        db      0

                times   4096 - ($ - $$) db 0
