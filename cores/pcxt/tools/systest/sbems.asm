; SBEMS.COM: checks the Sound Blaster (220h, IRQ 7, DMA 1) and the EMS
; memory (through its driver, LTEMM.EXE) from DOS. Each check's result on
; the screen and port E9h; "SBEMS OK" at the end if all passed.
;
;   EMS: the driver there; two pages allocated, each mapped in turn into
;        the same window (what the other holds must not show), one into two
;        windows at once (a write through one seen through the other)
;   SB:  the DSP's reset (AAh), its version (2.01), E0h's inverted byte, an
;        interrupt (F2h); a DMA playback of 256 bytes (its interrupt, the
;        8237's count run out; the bytes' sum on E9h, for the simulation's
;        count of what the DSP got); a DMA recording of 64 bytes into
;        memory that was cached (it must read 80h, the ADC's silence)
	cpu	186
	org	100h

SB	equ	220h

start:	mov	byte [fails], 0
	call	ems_test
	call	sb_test
	cmp	byte [fails], 0
	jne	.bad
	mov	si, m_ok
	call	say
	mov	ax, 4c00h
	int	21h
.bad:	mov	si, m_bad
	call	say
	mov	ax, 4c01h
	int	21h

; ---- EMS -----------------------------------------------------------------

ems_test:
	; the driver: INT 67h's vector to a device named EMMXXXX0
	push	es
	mov	ax, 3567h
	int	21h
	mov	di, 10
	mov	si, emm_name
	mov	cx, 8
	repe	cmpsb
	pop	es
	je	.there
	mov	si, m_noems
	jmp	fail
.there:	mov	ah, 41h				; the page frame
	int	67h
	or	ah, ah
	jnz	.err
	mov	[frame], bx
	mov	ah, 43h				; two pages
	mov	bx, 2
	int	67h
	or	ah, ah
	jnz	.err
	mov	[handle], dx
	; logical 0 in window 0: 'A' at its start; logical 1 there: 'B'
	mov	ax, 4400h
	xor	bx, bx
	int	67h
	or	ah, ah
	jnz	.err
	mov	es, [frame]
	mov	byte [es:0], 'A'
	mov	byte [es:3fffh], 'a'
	mov	ax, 4400h
	mov	bx, 1
	mov	dx, [handle]
	int	67h
	mov	byte [es:0], 'B'
	; logical 0 back: 'A' (the cache must not keep 'B')
	mov	ax, 4400h
	xor	bx, bx
	mov	dx, [handle]
	int	67h
	cmp	byte [es:0], 'A'
	jne	.bad
	cmp	byte [es:3fffh], 'a'
	jne	.bad
	; logical 1 in window 1 too: written through window 1, read
	; through... logical 1 in window 0 again
	mov	ax, 4401h
	mov	bx, 1
	mov	dx, [handle]
	int	67h
	or	ah, ah
	jnz	.err
	cmp	byte [es:4000h], 'B'
	jne	.bad
	mov	ax, 4400h
	mov	bx, 1
	mov	dx, [handle]
	int	67h
	mov	byte [es:4000h + 5], 'C'
	cmp	byte [es:5], 'C'
	jne	.bad
	push	ds
	pop	es
	mov	ah, 45h				; freed
	mov	dx, [handle]
	int	67h
	mov	si, m_ems
	jmp	pass
.err:	push	ds
	pop	es
	mov	si, m_emserr
	jmp	fail
.bad:	push	ds
	pop	es
	mov	ah, 45h
	mov	dx, [handle]
	int	67h
	mov	si, m_emsbad
	jmp	fail

; ---- Sound Blaster -------------------------------------------------------

sb_test:
	; the DSP's reset
	mov	dx, SB + 6
	mov	al, 1
	out	dx, al
	mov	cx, 100
.d:	in	al, dx
	loop	.d
	xor	al, al
	out	dx, al
	call	dsp_read
	jc	.none
	cmp	al, 0aah
	je	.reset
.none:	mov	si, m_nosb
	jmp	fail
.reset:	mov	al, 0e1h			; the version
	call	dsp_write
	call	dsp_read
	mov	ah, al				; (major)
	call	dsp_read			; (minor)
	cmp	ax, 0201h
	je	.ver
	mov	si, m_sbver
	call	fail
.ver:	mov	al, 0e0h
	call	dsp_write
	mov	al, 5ah
	call	dsp_write
	call	dsp_read
	cmp	al, 0a5h
	je	.e0
	mov	si, m_sbe0
	call	fail
.e0:	; the interrupt: IRQ 7 (INT 0Fh) unmasked, F2h
	mov	ax, 350fh
	int	21h
	mov	[old_irq], bx
	mov	[old_irq + 2], es
	push	ds
	pop	es
	mov	dx, irq7
	mov	ax, 250fh
	int	21h
	in	al, 21h
	mov	[old_mask], al
	and	al, 7fh
	out	21h, al
	mov	byte [irqs], 0
	mov	al, 0f2h
	call	dsp_write
	call	wait_irq
	jnc	.irq
	mov	si, m_sbirq
	call	fail
	jmp	.restore
.irq:	mov	si, m_sbint
	call	pass

	; DMA playback: 256 bytes (i * 7 + 3), 16 us a sample
	mov	di, buf
	mov	cx, 256
	xor	bx, bx
	xor	ax, ax
	mov	[sum], ax
.fill:	mov	al, bl
	mov	ah, 7
	mul	ah
	add	al, 3
	stosb
	xor	ah, ah
	add	[sum], ax
	inc	bx
	loop	.fill
	mov	al, 49h				; single, read (memory to the card), channel 1
	mov	cx, 256
	call	dma_setup
	mov	al, 0d1h			; the speaker on
	call	dsp_write
	mov	al, 40h				; time constant: 256 - 16 us
	call	dsp_write
	mov	al, 240
	call	dsp_write
	mov	byte [irqs], 0
	mov	al, 14h				; 8-bit single-cycle, 256 bytes
	call	dsp_write
	mov	al, 0ffh
	call	dsp_write
	xor	al, al
	call	dsp_write
	call	wait_irq
	jnc	.pdone
	mov	si, m_sbdma
	call	fail
	jmp	.restore
.pdone:	call	dma_left
	cmp	ax, 0ffffh
	je	.pok
	mov	si, m_sbcnt
	call	fail
	jmp	.restore
.pok:	mov	si, m_sbplay
	call	pass
	; the sum on E9h
	mov	si, m_sum
	call	e9str
	mov	ax, [sum]
	call	e9hex
	mov	al, 10
	out	0e9h, al

	; DMA recording: 64 bytes into a buffer just written with 00h (so its
	; lines are in the cache)
	mov	di, buf
	mov	cx, 64
	xor	al, al
	rep	stosb
	mov	si, buf				; (read too: certainly cached)
	mov	cx, 64
.rd:	lodsb
	loop	.rd
	mov	al, 45h				; single, write (the card to memory), channel 1
	mov	cx, 64
	call	dma_setup
	mov	byte [irqs], 0
	mov	al, 24h
	call	dsp_write
	mov	al, 63
	call	dsp_write
	xor	al, al
	call	dsp_write
	call	wait_irq
	jnc	.rdone
	mov	si, m_sbrec
	call	fail
	jmp	.restore
.rdone:	mov	si, buf
	mov	cx, 64
.chk:	lodsb
	cmp	al, 80h
	jne	.rbad
	loop	.chk
	mov	si, m_sbrok
	call	pass
	jmp	.restore
.rbad:	mov	si, m_sbrbad
	call	fail

.restore:
	mov	al, 0d3h			; the speaker off
	call	dsp_write
	mov	al, [old_mask]
	out	21h, al
	push	ds
	lds	dx, [old_irq]
	mov	ax, 250fh
	int	21h
	pop	ds
	ret

; DMA channel 1 for CX bytes at buf, mode AL
dma_setup:
	push	ax
	mov	al, 5				; channel 1 masked
	out	0ah, al
	pop	ax
	out	0bh, al
	out	0ch, al				; (the flip-flop)
	; buf's physical address: DS * 16 + buf
	mov	ax, ds
	mov	dx, ds
	shl	ax, 4
	shr	dx, 12
	add	ax, buf
	adc	dx, 0
	out	02h, al
	mov	al, ah
	out	02h, al
	mov	al, dl
	out	83h, al
	dec	cx
	mov	al, cl
	out	03h, al
	mov	al, ch
	out	03h, al
	mov	al, 1				; unmasked
	out	0ah, al
	ret

; AX: channel 1's count left
dma_left:
	out	0ch, al
	in	al, 03h
	mov	ah, al
	in	al, 03h
	xchg	al, ah
	ret

; Waits (a second at most) for an interrupt; CF set if none came
wait_irq:
	push	ds
	xor	ax, ax
	mov	ds, ax
	mov	bx, [46ch]
	pop	ds
.w:	sti
	cmp	byte [irqs], 0
	jne	.ok
	push	ds
	xor	ax, ax
	mov	ds, ax
	mov	ax, [46ch]
	pop	ds
	sub	ax, bx
	cmp	ax, 18
	jb	.w
	stc
	ret
.ok:	clc
	ret

irq7:	push	ax
	push	dx
	mov	dx, SB + 0eh			; the DSP's acknowledge
	in	al, dx
	inc	byte [cs:irqs]
	mov	al, 20h
	out	20h, al
	pop	dx
	pop	ax
	iret

dsp_write:
	push	cx
	push	ax
	mov	dx, SB + 0ch
	mov	cx, 0
.w:	in	al, dx
	test	al, 80h
	loopnz	.w
	pop	ax
	out	dx, al
	pop	cx
	ret

; AL: the DSP's next byte; CF set if none came
dsp_read:
	push	cx
	mov	dx, SB + 0eh
	mov	cx, 0
.w:	in	al, dx
	test	al, 80h
	jnz	.b
	loop	.w
	pop	cx
	stc
	ret
.b:	mov	dx, SB + 0ah
	in	al, dx
	pop	cx
	clc
	ret

; ---- Reports -------------------------------------------------------------

pass:	push	si
	mov	si, m_pass
	call	say0
	pop	si
	jmp	say
fail:	inc	byte [fails]
	push	si
	mov	si, m_fail
	call	say0
	pop	si
	jmp	say

; The string at SI (NUL-terminated) and a line end, to the screen and E9h
say:	call	say0
	mov	si, m_crlf
say0:	lodsb
	or	al, al
	jz	.e
	out	0e9h, al
	mov	dl, al
	mov	ah, 2
	int	21h
	jmp	say0
.e:	ret

e9str:	lodsb
	or	al, al
	jz	.e
	out	0e9h, al
	jmp	e9str
.e:	ret

e9hex:	mov	cx, 4
.l:	rol	ax, 4
	push	ax
	and	al, 0fh
	add	al, '0'
	cmp	al, '9'
	jbe	.d
	add	al, 7
.d:	out	0e9h, al
	pop	ax
	loop	.l
	ret

emm_name db	"EMMXXXX0"
m_ok	db	"SBEMS OK", 0
m_bad	db	"SBEMS FAILED", 0
m_pass	db	"pass: ", 0
m_fail	db	"FAIL: ", 0
m_crlf	db	13, 10, 0			; (E9h's lines end at the 10)
m_noems	db	"EMS: no driver", 0
m_emserr db	"EMS: the driver refused", 0
m_emsbad db	"EMS: a page's contents wrong", 0
m_ems	db	"EMS: pages map, remap and alias", 0
m_nosb	db	"SB: no DSP at 220h", 0
m_sbver	db	"SB: not DSP 2.01", 0
m_sbe0	db	"SB: E0h's byte wrong", 0
m_sbirq	db	"SB: no interrupt (IRQ 7)", 0
m_sbint	db	"SB: DSP 2.01, interrupt on IRQ 7", 0
m_sbdma	db	"SB: playback's interrupt did not come", 0
m_sbcnt	db	"SB: the 8237's count did not run out", 0
m_sbplay db	"SB: DMA playback", 0
m_sbrec	db	"SB: recording's interrupt did not come", 0
m_sbrbad db	"SB: recorded bytes wrong in memory", 0
m_sbrok	db	"SB: DMA recording into cached memory", 0
m_sum	db	"SB sum ", 0

fails	db	0
irqs	db	0
old_mask db	0
old_irq	dd	0
frame	dw	0
handle	dw	0
sum	dw	0
	align	16
buf:
