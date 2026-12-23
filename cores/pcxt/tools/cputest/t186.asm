; The 80186's instructions on rtl/cpu/cpu186.sv, each checked against what
; it does by 8086 instructions (or a known value). Runs on the bare CPU in
; sim/cpu/tb_cpu.cpp (-bin): loaded at 1000:0000, all segment registers
; 1000h, SP FFFEh; messages to port E9h; HLT at the end. Prints "186 OK" or
; the number of each test that fails.
	cpu	186
	org	0

start:	mov	si, msg_start
	call	puts
	mov	byte [fails], 0

; 1: PUSHA, POPA
	mov	byte [tnum], 1
	mov	ax, 1111h
	mov	cx, 2222h
	mov	dx, 3333h
	mov	bx, 4444h
	mov	bp, 5555h
	mov	si, 6666h
	mov	di, 7777h
	mov	[sp0], sp
	pusha
	mov	bp, sp
	cmp	word [bp+14], 1111h	; AX first, at the top
	jne	.f1
	cmp	word [bp+12], 2222h
	jne	.f1
	cmp	word [bp+10], 3333h
	jne	.f1
	cmp	word [bp+8], 4444h
	jne	.f1
	mov	ax, [sp0]
	cmp	[bp+6], ax		; SP as before PUSHA
	jne	.f1
	cmp	word [bp+4], 5555h
	jne	.f1
	cmp	word [bp+2], 6666h
	jne	.f1
	cmp	word [bp+0], 7777h
	jne	.f1
	xor	ax, ax
	mov	cx, ax
	mov	dx, ax
	mov	bx, ax
	mov	si, ax
	mov	di, ax
	popa
	cmp	sp, [sp0]
	jne	.f1
	cmp	ax, 1111h
	jne	.f1
	cmp	cx, 2222h
	jne	.f1
	cmp	dx, 3333h
	jne	.f1
	cmp	bx, 4444h
	jne	.f1
	cmp	bp, 5555h
	jne	.f1
	cmp	si, 6666h
	jne	.f1
	cmp	di, 7777h
	je	t2
.f1:	call	fail

; 2: PUSH immediate
t2:	mov	byte [tnum], 2
	push	1234h
	pop	ax
	cmp	ax, 1234h
	jne	.f
	push	byte -2
	pop	ax
	cmp	ax, 0fffeh
	jne	.f
	push	byte 7fh
	pop	ax
	cmp	ax, 007fh
	je	t3
.f:	call	fail

; 3: IMUL reg, r/m, immediate
t3:	mov	byte [tnum], 3
	mov	bx, 1000
	imul	ax, bx, 7
	jc	.f
	cmp	ax, 7000
	jne	.f
	mov	word [var], -300
	imul	cx, [var], byte -3
	jo	.f
	cmp	cx, 900
	jne	.f
	imul	ax, bx, 1000		; 1000000: overflows
	jno	.f
	jnc	.f
	cmp	ax, 4240h		; 1000000 & FFFFh
	jne	.f
	mov	dx, -2
	imul	dx, dx, 3000h		; -6000h: fits, sign
	jc	.f
	cmp	dx, 0a000h
	je	t4
.f:	call	fail

; 4: shifts and rotates by an immediate, counts masked to 5 bits
t4:	mov	byte [tnum], 4
	mov	ax, 1234h
	shl	ax, 4
	cmp	ax, 2340h
	jne	.f
	mov	bx, 8001h
	ror	bx, 3
	cmp	bx, 3000h
	jne	.f
	mov	byte [var], 80h
	sar	byte [var], 2
	cmp	byte [var], 0e0h
	jne	.f
	mov	ax, 1
	stc
	rcl	ax, 2			; 1 -> 0000_0110 with CF in at bit 1
	cmp	ax, 6
	jne	.f
	mov	ax, 1
	mov	cl, 33			; 33 & 31 = 1
	shl	ax, cl
	cmp	ax, 2
	jne	.f
	mov	ax, 8000h
	shr	ax, 32			; count 0: unchanged
	cmp	ax, 8000h
	je	t5
.f:	call	fail

; 5: ENTER, LEAVE
t5:	mov	byte [tnum], 5
	mov	bp, 0abcdh
	mov	[sp0], sp
	enter	8, 0
	mov	ax, [sp0]
	sub	ax, 2
	cmp	bp, ax			; BP: the frame, where the old BP is
	jne	.f
	cmp	word [bp], 0abcdh
	jne	.f
	mov	ax, bp
	sub	ax, 8
	cmp	sp, ax
	jne	.f
	leave
	cmp	sp, [sp0]
	jne	.f
	cmp	bp, 0abcdh
	jne	.f
	; nesting level 3: the old frame's two pointers copied, then the new
	mov	bp, sp
	sub	bp, 100h		; an outer frame, below us
	mov	word [bp-2], 1111h	; its display
	mov	word [bp-4], 2222h
	mov	[sp0], sp
	mov	[var], bp
	enter	4, 3
	mov	ax, [sp0]
	sub	ax, 2
	cmp	bp, ax
	jne	.f
	mov	ax, [var]
	cmp	[bp], ax		; old BP
	jne	.f
	cmp	word [bp-2], 1111h
	jne	.f
	cmp	word [bp-4], 2222h
	jne	.f
	cmp	[bp-6], bp		; the new frame pointer
	jne	.f
	lea	ax, [bp-6-4]
	cmp	sp, ax
	jne	.f
	leave
	cmp	sp, [sp0]
	je	t6
.f:	call	fail

; 6: BOUND: in range nothing; out of range INT 5, which returns to the
; BOUND (here the handler moves AX into range)
t6:	mov	byte [tnum], 6
	xor	ax, ax
	mov	es, ax
	mov	word [es:5*4], int5
	mov	[es:5*4+2], cs
	push	cs
	pop	es
	mov	word [bnds], 10
	mov	word [bnds+2], 20
	mov	byte [hits], 0
	mov	ax, 15
	bound	ax, [bnds]
	cmp	byte [hits], 0
	jne	.f
	mov	ax, -5
	bound	ax, [bnds]
	cmp	byte [hits], 1
	jne	.f
	cmp	ax, 10
	je	t7
.f:	call	fail

; 7: INS, OUTS (this bench's I/O reads give FFh)
t7:	mov	byte [tnum], 7
	mov	di, buf
	mov	cx, 3
	mov	dx, 80h
	cld
	rep	insb
	cmp	di, buf+3
	jne	.f
	cmp	word [buf], 0ffffh
	jne	.f
	cmp	byte [buf+2], 0ffh
	jne	.f
	mov	si, msg_outs
	mov	cx, msg_outs_end - msg_outs
	mov	dx, 0e9h
	rep	outsb
	cmp	si, msg_outs_end
	je	done
.f:	call	fail

done:	cmp	byte [fails], 0
	jne	.bad
	mov	si, msg_ok
	call	puts
.bad:	mov	si, msg_nl
	call	puts
	hlt

int5:	inc	byte [hits]
	mov	ax, 10
	iret

fail:	push	ax
	inc	byte [fails]
	mov	al, ' '
	out	0e9h, al
	mov	al, [tnum]
	add	al, '0'
	out	0e9h, al
	pop	ax
	ret

puts:	lodsb
	or	al, al
	jz	.e
	out	0e9h, al
	jmp	puts
.e:	ret

msg_start	db	"186 test:", 0
msg_outs	db	" outs"
msg_outs_end:
msg_ok		db	" 186 OK", 0
msg_nl		db	10, 0

tnum	db	0
fails	db	0
hits	db	0
sp0	dw	0
var	dw	0
bnds	dw	0, 0
buf	db	0, 0, 0, 0
