; UMB.SYS: the PC's upper memory for DOS, as an XMS driver that has only
; an upper memory block (XMS function 10h) to give: no extended memory, no
; HMA (an 80186 has neither). The FreeDOS kernel takes the block with
; DOS=UMB, for DEVICEHIGH, SHELLHIGH, LH and its own tables.
;
;   DEVICE=UMB.SYS       CA00-DFFF (88K): the RAM past the ROMs (rtl/pcxt.sv)
;   DEVICE=UMB.SYS /E    CA00-EFFF (152K): E0000-EFFFF too, for a boot
;                        without the EMS driver (the page frame's windows
;                        set to the board's pages 0-3, contiguous RAM)
;
; The memory is tested before it is offered: a 1K block that does not read
; back what was written to it means no RAM there (or two blocks that are
; the same memory). D000 on must pass, or nothing is installed; CA00-CFFF
; is added if it passes (older bitstreams have no RAM there).
;
;   nasm -f bin -o UMB.SYS umb.asm
                cpu     8086
                org     0

EMS_PORT        equ     260h            ; the EMS board's page registers

header:         dd      -1
                dw      8000h           ; a character device
                dw      strategy
                dw      interrupt
                db      'UMB$$$$$'

; ---- resident ----
req             dd      0
old2f           dd      0
umb_seg         dw      0D000h          ; (CA00h if that is RAM)
umb_size        dw      1000h           ; paragraphs
umb_free        db      1

int2f:          cmp     ax, 4300h       ; XMS installed?
                jne     .addr
                mov     al, 80h
                iret
.addr:          cmp     ax, 4310h       ; XMS entry point
                jne     .old
                push    cs
                pop     es
                mov     bx, xms
                iret
.old:           jmp     far [cs:old2f]

; The XMS entry point (the short jump: where others may hook in)
xms:            jmp     short .go
                nop
                nop
                nop
.go:            cmp     ah, 10h
                je      .umb
                test    ah, ah
                jnz     .08
                mov     ax, 0200h       ; version 2.00, driver 0, no HMA
                xor     bx, bx
                xor     dx, dx
                retf
.08:            cmp     ah, 08h         ; free extended memory: none
                jne     .no
                xor     ax, ax
                xor     dx, dx
                mov     bl, 0A0h
                retf
.no:            xor     ax, ax          ; anything else: not implemented
                mov     bl, 80h
                retf
.umb:           cmp     byte [cs:umb_free], 0
                je      .none
                cmp     dx, [cs:umb_size]
                ja      .small
                mov     byte [cs:umb_free], 0
                mov     ax, 1
                mov     bx, [cs:umb_seg]
                mov     dx, [cs:umb_size]
                retf
.small:         xor     ax, ax          ; only a smaller one (DX its size)
                mov     bl, 0B0h
                mov     dx, [cs:umb_size]
                retf
.none:          xor     ax, ax          ; none left
                mov     bl, 0B1h
                xor     dx, dx
                retf

strategy:       mov     [cs:req], bx
                mov     [cs:req + 2], es
                retf

interrupt:      push    ax
                push    bx
                push    es
                les     bx, [cs:req]
                cmp     byte [es:bx + 2], 0
                jne     .bad
                call    init
                jmp     .done
.bad:           mov     word [es:bx + 3], 8103h  ; unknown command
.done:          pop     es
                pop     bx
                pop     ax
                retf

resident_end:

; ---- init (discarded) ----
init:           push    cx
                push    dx
                push    si
                push    di
                push    ds
                push    cs
                pop     ds
                ; the command line: /E for E000 too
                push    es
                push    bx
                les     si, [es:bx + 18]
.arg:           mov     al, [es:si]
                inc     si
                cmp     al, 13
                je      .args_done
                cmp     al, 10
                je      .args_done
                test    al, al
                jz      .args_done
                cmp     al, '/'
                jne     .arg
                mov     al, [es:si]
                and     al, 0DFh
                cmp     al, 'E'
                jne     .arg
                mov     word [umb_size], 2000h
                ; the page frame's four windows onto pages 0-3
                mov     dx, EMS_PORT
                xor     al, al
.pg:            out     dx, al
                inc     dx
                inc     al
                cmp     al, 4
                jb      .pg
                jmp     .arg
.args_done:     pop     bx
                pop     es

                ; D000 on: must be RAM
                mov     ax, 0D000h
                mov     cx, [umb_size]
                call    test_ram
                jc      .fail
                ; CA00-CFFF too, if it is RAM (not on older bitstreams)
                mov     ax, 0CA00h
                mov     cx, 0600h
                call    test_ram
                jc      .installed
                mov     word [umb_seg], 0CA00h
                add     word [umb_size], 0600h

.installed:
                ; installed (INT 21h 35h returns the vector in ES:BX, the
                ; request header's pointer)
                push    es
                push    bx
                mov     ax, 352Fh
                int     21h
                mov     [old2f], bx
                mov     [old2f + 2], es
                mov     ax, 252Fh
                mov     dx, int2f
                int     21h
                pop     bx
                pop     es
                mov     dx, msg_head
                mov     ah, 9
                int     21h
                mov     ax, [umb_size]  ; K: paragraphs / 64
                mov     cl, 6
                shr     ax, cl
                call    print_dec
                mov     dx, msg_at
                mov     ah, 9
                int     21h
                mov     ax, [umb_seg]
                call    print_hex
                mov     dx, msg_dash
                mov     ah, 9
                int     21h
                mov     ax, [umb_seg]
                add     ax, [umb_size]
                dec     ax
                call    print_hex
                mov     dx, msg_crlf
                mov     ah, 9
                int     21h
                mov     word [es:bx + 14], resident_end
                mov     [es:bx + 16], cs
                mov     word [es:bx + 3], 0100h
                jmp     .out

.fail:          mov     dx, msg_fail
                mov     ah, 9
                int     21h
                mov     word [es:bx + 14], 0
                mov     [es:bx + 16], cs
                mov     word [es:bx + 3], 810Ch  ; general failure
.out:           pop     ds
                pop     di
                pop     si
                pop     dx
                pop     cx
                ret

; Tests CX paragraphs of memory from segment AX (a multiple of 1K): a word
; in each 1K block, all written, then all read, with two patterns (two
; blocks that are the same memory differ in one). CF set: not RAM.
test_ram:       push    es
                push    bx
                push    dx
                push    di
                mov     bx, ax
                shr     cx, 1
                shr     cx, 1
                shr     cx, 1
                shr     cx, 1
                shr     cx, 1
                shr     cx, 1           ; 1K blocks
                mov     dl, 2
.pass:          mov     ax, bx
                push    cx
.wr:            mov     es, ax
                mov     di, ax
                xor     di, 5AA5h
                test    dl, 1
                jz      .w1
                not     di
.w1:            mov     [es:0], di
                add     ax, 64
                loop    .wr
                pop     cx
                mov     ax, bx
                push    cx
.rd:            mov     es, ax
                mov     di, ax
                xor     di, 5AA5h
                test    dl, 1
                jz      .r1
                not     di
.r1:            cmp     [es:0], di
                jne     .bad
                add     ax, 64
                loop    .rd
                pop     cx
                dec     dl
                jnz     .pass
                clc
                jmp     .out
.bad:           pop     cx
                stc
.out:           pop     di
                pop     dx
                pop     bx
                pop     es
                ret

; AX in decimal / as four hex digits, through DOS
print_dec:      push    ax
                push    bx
                push    cx
                push    dx
                mov     bx, 10
                xor     cx, cx
.div:           xor     dx, dx
                div     bx
                push    dx
                inc     cx
                test    ax, ax
                jnz     .div
.put:           pop     dx
                add     dl, '0'
                mov     ah, 2
                int     21h
                loop    .put
                pop     dx
                pop     cx
                pop     bx
                pop     ax
                ret
print_hex:      push    ax
                push    cx
                push    dx
                mov     cx, 4
.dig:           push    cx
                mov     cl, 4
                rol     ax, cl
                pop     cx
                push    ax
                and     al, 0Fh
                add     al, '0'
                cmp     al, '9'
                jbe     .d
                add     al, 7
.d:             mov     dl, al
                mov     ah, 2
                int     21h
                pop     ax
                loop    .dig
                pop     dx
                pop     cx
                pop     ax
                ret

msg_head:       db      'UMB: $'
msg_at:         db      'K of upper memory at $'
msg_dash:       db      '-$'
msg_crlf:       db      13, 10, '$'
msg_fail:       db      'UMB: no RAM at D000, nothing installed', 13, 10, '$'
