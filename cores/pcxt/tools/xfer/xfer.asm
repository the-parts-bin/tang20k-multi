; XFER.COM: files from the computer at the board's USB serial port onto the
; PC's disk (the SD card), through the PC's serial link (2E0h,
; rtl/serial/serial_link.sv). The computer's side is tools/xfer/xfer.py.
;
;   XFER [rate]     rate 0-6: 115200, 230400, 460800, 921600, 1500000,
;                   2000000, 3000000 baud (the default, 6); Esc quits
;
; Frames from the computer:
;   55h AAh, seq, type, length (2 bytes, at most 4096), payload, sum (2)
; the sum over seq to the payload's end: for each byte, sum = rol(sum, 1)
; + byte (16 bits). Types:
;   'P' ping (nothing done)
;   'M' make the directories of the path in the payload (each, if missing)
;   'O' create the file the payload names (its directories too), for 'D'
;   'D' data for the file
;   'C' close it; the payload is its DOS time and date (2 bytes each), or
;       nothing
;   'Q' quit
; Each is answered with two bytes: 'K' and its seq (done), 'N' and its seq
; (it came damaged: send it again), or 'E' and the DOS error code. A frame
; with the seq of the last one done is answered again and not done again
; (the answer was lost).
	cpu	186
	org	100h

LINK	equ	2e0h
BUFLEN	equ	4096

start:	mov	dx, banner
	mov	ah, 9
	int	21h
	; the rate from the command line
	mov	si, 81h
.skip:	lodsb
	cmp	al, ' '
	je	.skip
	sub	al, '0'
	cmp	al, 6
	jbe	.r
	mov	al, 6
.r:	mov	[rate], al
	mov	bl, al
	xor	bh, bh
	shl	bx, 1
	mov	dx, [rates + bx]
	mov	ah, 9
	int	21h
	mov	dx, banner2
	mov	ah, 9
	int	21h
	mov	al, [rate]
	mov	dx, LINK + 4
	out	dx, al
	; empty the receive queue
.flush:	mov	dx, LINK + 1
	in	al, dx
	test	al, 1
	jz	main
	mov	dx, LINK
	in	al, dx
	jmp	.flush

; ---- A frame: its sync, the header, the payload and the sum
main:	call	getb_idle
	jc	quit
	cmp	al, 55h
	jne	main
.aa:	call	getb_idle
	jc	quit
	cmp	al, 0aah
	je	.hdr
	cmp	al, 55h
	je	.aa
	jmp	main
.hdr:	mov	di, hdr
	mov	cx, 4
	call	getn
	jc	main				; (cut short: the computer sends it again)
	mov	cx, [hdr + 2]
	cmp	cx, BUFLEN
	ja	nak
	mov	di, buf
	add	cx, 2
	call	getn
	jc	main
	; the sum
	mov	si, hdr
	mov	cx, 4
	xor	bx, bx
	call	sum
	mov	si, buf
	mov	cx, [hdr + 2]
	call	sum
	mov	si, buf
	add	si, [hdr + 2]
	cmp	bx, [si]
	jne	nak
	; the same frame again: its answer again
	mov	al, [hdr]
	cmp	al, [last]
	jne	.new
	cmp	byte [have_last], 0
	je	.new
	mov	al, [ans]
	mov	ah, [ans + 1]
	call	reply
	jmp	main
.new:	mov	[last], al
	mov	byte [have_last], 1
	mov	al, [hdr + 1]
	cmp	al, 'P'
	je	ok
	cmp	al, 'D'
	je	f_data
	cmp	al, 'O'
	je	f_open
	cmp	al, 'C'
	je	f_close
	cmp	al, 'M'
	je	f_mkdir
	cmp	al, 'Q'
	je	f_quit
	mov	al, 1				; (an unknown type: DOS's "invalid function")
	jmp	err

ok:	mov	al, 'K'
	mov	ah, [hdr]
	jmp	answer
err:	mov	ah, al
	mov	al, 'E'
answer:	mov	[ans], al
	mov	[ans + 1], ah
	call	reply
	jmp	main
nak:	mov	al, 'N'
	mov	ah, [hdr]
	call	reply
	jmp	main

; ---- The frames' work

f_data:	mov	bx, [handle]
	or	bx, bx
	jz	.no
	mov	cx, [hdr + 2]
	mov	dx, buf
	mov	ah, 40h
	int	21h
	jc	err
	cmp	ax, [hdr + 2]
	je	.ok
	mov	al, 27h				; (the disk is full)
	jmp	err
.ok:	add	word [total], ax
	adc	word [total + 2], 0
	jmp	ok
.no:	mov	al, 6				; (no file open: "invalid handle")
	jmp	err

f_open:	call	close
	call	path
	call	mkdirs
	mov	si, pbuf			; (its name on the screen)
	call	print0
	mov	dx, crlf
	mov	ah, 9
	int	21h
	mov	dx, pbuf
	xor	cx, cx
	mov	ah, 3ch
	int	21h
	jc	err
	mov	[handle], ax
	jmp	ok

f_close:
	mov	bx, [handle]
	or	bx, bx
	jz	ok
	cmp	word [hdr + 2], 4
	jne	.c
	mov	cx, [buf]
	mov	dx, [buf + 2]
	mov	ax, 5701h
	int	21h
.c:	call	close
	jmp	ok

f_mkdir:
	call	path
	call	mkdirs
	mov	dx, pbuf			; (and the last part itself)
	mov	ah, 39h
	int	21h
	jmp	ok

f_quit:	call	close
	mov	al, 'K'
	mov	ah, [hdr]
	call	reply
quit:	call	close
	; the answer out, then the link back to 115200 baud (port E9h's rate)
.w:	mov	dx, LINK + 1
	in	al, dx
	test	al, 8
	jz	.w
	xor	al, al
	mov	dx, LINK + 4
	out	dx, al
	mov	dx, bye
	mov	ah, 9
	int	21h
	mov	ax, 4c00h
	int	21h

; ---- Helpers

; The payload as a NUL-terminated path in pbuf
path:	mov	si, buf
	mov	di, pbuf
	mov	cx, [hdr + 2]
	cmp	cx, 127
	jbe	.c
	mov	cx, 127
.c:	rep	movsb
	mov	byte [di], 0
	ret

; Each directory on the way to the path in pbuf (errors, as "it is
; there", ignored)
mkdirs:	mov	si, pbuf
.n:	lodsb
	or	al, al
	jz	.e
	cmp	al, '\'
	jne	.n
	cmp	si, pbuf + 1			; (a leading backslash)
	je	.n
	cmp	byte [si - 2], ':'		; ("C:\")
	je	.n
	mov	byte [si - 1], 0
	mov	dx, pbuf
	mov	ah, 39h
	int	21h
	mov	byte [si - 1], '\'
	jmp	.n
.e:	ret

close:	mov	bx, [handle]
	or	bx, bx
	jz	.e
	mov	ah, 3eh
	int	21h
	mov	word [handle], 0
.e:	ret

; The NUL-terminated string at SI on the screen
print0:	lodsb
	or	al, al
	jz	.e
	mov	dl, al
	mov	ah, 2
	int	21h
	jmp	print0
.e:	ret

; BX = the sum of BX and the CX bytes at SI
sum:	jcxz	.e
.l:	rol	bx, 1
	lodsb
	add	bl, al
	adc	bh, 0
	loop	.l
.e:	ret

; The two bytes AL, AH to the computer
reply:	mov	dx, LINK
	out	dx, al
	mov	al, ah
	out	dx, al
	ret

; A byte into AL, waiting as long as it takes; CF set if Esc was pressed
getb_idle:
	mov	dx, LINK + 1
.w:	in	al, dx
	test	al, 1
	jnz	.b
	mov	ah, 1
	int	16h
	jz	.w
	xor	ah, ah
	int	16h
	cmp	al, 27
	jne	.w
	stc
	ret
.b:	mov	dx, LINK
	in	al, dx
	clc
	ret

; CX bytes to DI, as they come, a second at most between them; CF set if
; they stopped coming
getn:	push	es
	push	ds
	pop	es
	mov	bx, cx				; BX: still to come
	call	ticks
	mov	[t0], ax
.w:	or	bx, bx
	jz	.done
	mov	dx, LINK + 2
	in	al, dx
	inc	dx
	mov	cl, al
	in	al, dx
	mov	ch, al				; CX: waiting
	jcxz	.t
	cmp	cx, bx
	jbe	.take
	mov	cx, bx
.take:	sub	bx, cx
	mov	dx, LINK
	rep	insb
	call	ticks
	mov	[t0], ax
	jmp	.w
.t:	call	ticks
	sub	ax, [t0]
	cmp	ax, 18
	jb	.w
	pop	es
	stc
	ret
.done:	pop	es
	clc
	ret

; The BIOS's tick count (low word) in AX
ticks:	push	ds
	xor	ax, ax
	mov	ds, ax
	mov	ax, [46ch]
	pop	ds
	ret

banner	db	"XFER: files from the computer onto this disk (tools/xfer/xfer.py)", 13, 10
	db	"waiting at $"
banner2	db	" baud; Esc quits", 13, 10, '$'
bye	db	"XFER: done", 13, 10, '$'
crlf	db	13, 10, '$'
rates	dw	r0, r1, r2, r3, r4, r5, r6
r0	db	"115200$"
r1	db	"230400$"
r2	db	"460800$"
r3	db	"921600$"
r4	db	"1500000$"
r5	db	"2000000$"
r6	db	"3000000$"

rate	db	6
last	db	0
have_last db	0
ans	db	0, 0
handle	dw	0
total	dd	0
t0	dw	0
hdr	db	0, 0, 0, 0
pbuf	times 128 db 0
buf:
