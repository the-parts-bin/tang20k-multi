; A boot sector that runs FreeDOS's string functions' entry and exit
; (Watcom's helper, as kernel 2046 has it at 0070:3A88/3AD9) over and over,
; with the stack where the kernel's init has it (9D97:26xx): the exit moves
; the return address over the arguments, writing it and the saved BP, and
; RET reads it back. On the board, kernel 2046 found the argument there
; instead after REP string instructions.
;
; fstrlen(far char *) is called with the string's segment 9000h: a RET that
; reads the argument instead of the return address lands at 0000:9000,
; where a far jump to "bad" counts it and carries on.
;
; Variants, each 1280 calls over SP = 2400h-267Eh (below A0000):
;   0  nothing before the call
;   1  REP STOSB of 256 bytes just before (as memset)
;   2  REPNE SCASB over 256 bytes just before
;   3  REP STOSB of 256 bytes into the stack's own area just before
; Prints each variant's count of bad returns, on the screen and out of port
; E9h (the USB serial port, 115200 baud); then again, forever.
;
;   nasm -f bin -o epitest.bin epitest.asm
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
msg_load:       db      "epitest: load failed", 13, 10, 0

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

STR_SEG         equ     9000h           ; the string's segment: a bad RET goes to 0:9000
TEST_SS         equ     9D97h

main:           mov     si, msg_hello
                call    puts
                ; the landing pad at 0000:9000: JMP FAR 0000:bad
                mov     byte [STR_SEG], 0EAh
                mov     word [STR_SEG + 1], bad
                mov     word [STR_SEG + 3], 0
                ; the string, at 9000:0010 ("ab")
                push    ds
                mov     ax, STR_SEG
                mov     ds, ax
                mov     word [0010h], 'ab'
                mov     byte [0012h], 0
                pop     ds
.round:         xor     bp, bp
.variant:       mov     [variant], bp
                mov     word [bads], 0
                mov     word [wrong], 0
                mov     word [sp_try], 2400h
.call:          cli
                mov     [save_sp], sp
                mov     ax, TEST_SS
                mov     ss, ax
                mov     sp, [sp_try]
                sti
                ; what comes before
                mov     bx, [variant]
                cmp     bl, 1
                je      .stos
                cmp     bl, 2
                je      .scas
                cmp     bl, 3
                je      .stos_stack
                jmp     .go
.stos:          mov     ax, 8000h
                mov     es, ax
                xor     di, di
                mov     cx, 256
                xor     al, al
                rep     stosb
                jmp     .go
.scas:          mov     ax, 8000h
                mov     es, ax
                xor     di, di
                mov     cx, 256
                mov     al, 0FFh
                repne   scasb
                jmp     .go
.stos_stack:    push    ss
                pop     es
                mov     di, sp
                sub     di, 300h
                mov     cx, 256
                xor     al, al
                rep     stosb
.go:            push    word STR_SEG
                push    word 0010h
                call    fstrlen
                cmp     ax, 2
                je      .back
                inc     word [cs:wrong]
.back:          cli
                xor     ax, ax
                mov     ss, ax
                mov     sp, [save_sp]
                sti
                add     word [sp_try], 2
                cmp     word [sp_try], 2680h
                jb      .call
                ; four passes of the SP range per variant: 4096 calls
                inc     word [reps]
                test    word [reps], 3
                jz      .report
                mov     word [sp_try], 2400h
                jmp     .call
.report:        mov     si, msg_var
                call    puts
                mov     ax, [variant]
                add     al, '0'
                call    putc
                mov     si, msg_bad
                call    puts
                mov     ax, [bads]
                call    hex4
                mov     si, msg_wrong
                call    puts
                mov     ax, [wrong]
                call    hex4
                call    crlf
                mov     bp, [variant]
                inc     bp
                cmp     bp, 4
                jb      .variant
                jmp     .round

; A bad RET landed at 0000:9000 (and jumped here, CS = 0)
bad:            cli
                xor     ax, ax
                mov     ds, ax
                inc     word [bads]
                jmp     main.back

; ---- Watcom's helper and fstrlen, as kernel 2046 has them
helper:         pop     ax
                push    bp
                mov     bp, sp
                push    bx
                push    cx
                push    es
                push    si
                push    di
                push    ds
                push    ds
                pop     es
                cld
                jmp     ax
fstrlen:        call    helper
                les     di, [bp + 4]
                mov     bl, 4
                mov     al, 0
                mov     cx, 0FFFFh
                repne   scasb
                mov     ax, cx
                not     ax
                dec     ax
                ; the exit
                lds     di, [bp + 0]
                mov     bh, 0
                add     bp, bx
                mov     [bp + 2], ds
                mov     [bp + 0], di
                pop     ds
                pop     di
                pop     si
                pop     es
                pop     cx
                pop     bx
                mov     sp, bp
                pop     bp
                ret

msg_hello:      db      13, 10, "epitest: FreeDOS's string exit, SS 9D97, SP 2400-267E", 13, 10
                db      "variants: 0 alone, 1 after REP STOSB, 2 after REPNE SCASB, 3 STOSB near the stack", 13, 10, 0
msg_var:        db      "variant ", 0
msg_bad:        db      ": bad returns ", 0
msg_wrong:      db      ", wrong lengths ", 0

variant:        dw      0
bads:           dw      0
wrong:          dw      0
reps:           dw      0
sp_try:         dw      0
save_sp:        dw      0

                times   4096 - ($ - $$) db 0
