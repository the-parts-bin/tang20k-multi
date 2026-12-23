; EMSPAGES.COM: every page of the EMS memory through its driver (INT 67h),
; and the driver's handles with more than 128 pages. On the screen and out
; of port E9h; "EMSPAGES OK" at the end if all passed.
;
;   1  the page counts; one handle with all that is free
;   2  each of its pages written with its number (first and last word),
;      through each window in turn, then all read through the next window
;   3  57h: 40000 bytes moved from page 3 on to the last pages, read back
;   4  51h: the handle cut to 130 pages, a second one given the rest, the
;      second cut to 20 and the first grown by 60: the pages each kept hold
;      what they held
;   5  both freed: as many pages free as at the start
;
; It needs at least 210 free pages (the PC has 255).
;
;   nasm -f bin -o EMSPAGES.COM emspages.asm
		cpu	186
		org	100h

start:		cld
		mov	ax, 3567h
		int	21h
		mov	di, 10
		mov	si, emmname
		mov	cx, 8
		repe	cmpsb
		mov	si, m_none
		jne	fail_si
		push	ds
		pop	es

		; 1: the counts
		mov	ah, 41h
		call	ems
		mov	[frame], bx
		mov	ah, 42h
		call	ems
		mov	[free], bx
		push	bx
		mov	ax, dx
		call	dec_out
		mov	si, m_total
		call	puts
		pop	ax
		call	dec_out
		mov	si, m_free
		call	puts
		mov	si, m_few
		cmp	word [free], 210
		jb	fail_si
		mov	bx, [free]
		mov	ah, 43h
		call	ems
		mov	[h1], dx

		; 2: every page
		mov	byte [step], '2'
		mov	bp, 0A500h		; the pattern
		xor	bx, bx
.w:		call	fill
		inc	bx
		cmp	bx, [free]
		jb	.w
		xor	bx, bx
		mov	cx, [free]
		call	check
		mov	si, m_pages
		call	puts

		; 3: a region moved, EMS to EMS. Pages 3, 4 and 5 (the last in
		; part), so the first words of three pages, the last of two
		mov	byte [step], '3'
		mov	ax, [h1]
		mov	[mv_sh], ax
		mov	[mv_dh], ax
		mov	ax, [free]
		sub	ax, 3
		mov	[mv_dp], ax
		mov	si, mv
		mov	ax, 5700h
		call	ems
		mov	bx, [free]
		sub	bx, 3
		mov	si, 3
		mov	cx, 3
.m:		mov	al, 0
		mov	dx, [h1]
		call	map
		mov	es, [frame]
		mov	ax, si
		xor	ax, bp
		cmp	[es:0], ax
		jne	bad
		cmp	cx, 1
		je	.m1
		cmp	[es:3FFEh], ax
		jne	bad
.m1:		inc	bx
		inc	si
		loop	.m
		mov	si, m_move
		call	puts

		; 4: handles cut and grown
		mov	byte [step], '4'
		mov	dx, [h1]
		mov	bx, 130
		mov	ah, 51h
		call	ems
		mov	bx, [free]
		sub	bx, 130
		mov	ah, 43h
		call	ems
		mov	[h2], dx
		mov	ax, [h1]		; (the second's pages, their own pattern)
		mov	[h_tmp], ax
		mov	[h1], dx
		mov	bp, 5A00h
		xor	bx, bx
.w2:		call	fill
		inc	bx
		mov	ax, [free]
		sub	ax, 130
		cmp	bx, ax
		jb	.w2
		mov	dx, [h2]
		mov	bx, 20
		mov	ah, 51h
		call	ems
		mov	dx, [h_tmp]
		mov	bx, 190
		mov	ah, 51h
		call	ems
		xor	bx, bx			; the second's 20
		mov	cx, 20
		call	check
		mov	ax, [h_tmp]		; the first's 130
		mov	[h1], ax
		mov	bp, 0A500h
		xor	bx, bx
		mov	cx, 130
		call	check
		mov	bx, 130			; its 60 new ones
.w3:		call	fill
		inc	bx
		cmp	bx, 190
		jb	.w3
		xor	bx, bx
		mov	cx, 190
		call	check
		mov	ax, [h2]		; which are not the second's
		mov	[h1], ax
		mov	bp, 5A00h
		xor	bx, bx
		mov	cx, 20
		call	check
		mov	ax, [h_tmp]
		mov	[h1], ax
		mov	si, m_realloc
		call	puts

		; 5: freed
		mov	byte [step], '5'
		mov	dx, [h1]
		mov	ah, 45h
		call	ems
		mov	word [h1], 0
		mov	dx, [h2]
		mov	ah, 45h
		call	ems
		mov	word [h2], 0
		mov	ah, 42h
		call	ems
		cmp	bx, [free]
		jne	bad
		mov	si, m_ok
		call	puts
		mov	ax, 4C00h
		int	21h

; INT 67h, or the end with its error
ems:		mov	[func], ah
		int	67h
		or	ah, ah
		jnz	.e
		ret
.e:		mov	al, ah
		mov	ah, 0
		push	ax
		mov	si, m_err
		call	puts
		mov	al, [func]
		mov	ah, 0
		call	dec_out
		mov	si, m_status
		call	puts
		pop	ax
		call	dec_out
		jmp	bad.s

; The handle DX's page BX in the window AL
map:		mov	ah, 44h
		jmp	ems

; The handle h1's page BX written with its number (BP: the pattern)
fill:		mov	al, bl
		and	al, 3
		mov	dx, [h1]
		call	map
		call	window
		mov	ax, bx
		xor	ax, bp
		mov	[es:0], ax
		mov	[es:3FFEh], ax
		ret

; CX of h1's pages from BX on, each through the window after fill's
check:		mov	al, bl
		inc	al
		and	al, 3
		push	ax
		mov	dx, [h1]
		call	map
		pop	ax
		push	bx
		mov	bl, al
		call	window
		pop	bx
		mov	ax, bx
		xor	ax, bp
		cmp	[es:0], ax
		jne	bad
		cmp	[es:3FFEh], ax
		jne	bad
		inc	bx
		loop	check
		ret

; ES: the window BL (bits 1-0)
window:		push	ax
		mov	al, bl
		and	ax, 3
		shl	ax, 10
		add	ax, [frame]
		mov	es, ax
		pop	ax
		ret

bad:		push	bx
		mov	si, m_bad
		call	puts
		pop	ax
		call	dec_out
.s:		mov	si, m_step
		call	puts
		mov	dx, [h1]		; (give the pages back)
		call	free_dx
		mov	dx, [h2]
		call	free_dx
		mov	si, m_fail
fail_si:	push	cs
		pop	ds
		call	puts
		mov	ax, 4C01h
		int	21h
free_dx:	or	dx, dx
		jz	.r
		mov	ah, 45h
		int	67h
.r:		ret

; AX in decimal
dec_out:	push	bx
		push	cx
		push	dx
		mov	bx, 10
		xor	cx, cx
.d:		xor	dx, dx
		div	bx
		push	dx
		inc	cx
		or	ax, ax
		jnz	.d
.o:		pop	ax
		add	al, '0'
		call	putc
		loop	.o
		pop	dx
		pop	cx
		pop	bx
		ret

puts:		lodsb
		or	al, al
		jz	putc.r
		call	putc
		jmp	puts
putc:		push	dx
		out	0E9h, al
		mov	dl, al
		mov	ah, 2
		int	21h
		pop	dx
.r:		ret

emmname		db	"EMMXXXX0"
m_none		db	"no EMS driver", 13, 10, 0
m_total		db	" pages, ", 0
m_free		db	" free", 13, 10, 0
m_few		db	"fewer than 210 pages free", 13, 10, 0
m_pages		db	"pass: every page its own", 13, 10, 0
m_move		db	"pass: a region moved", 13, 10, 0
m_realloc	db	"pass: handles cut and grown", 13, 10, 0
m_ok		db	"EMSPAGES OK", 13, 10, 0
m_err		db	"INT 67h function ", 0
m_status	db	" status ", 0
m_bad		db	"wrong at page ", 0
m_step		db	", step "
step		db	"1", 13, 10, 0
m_fail		db	"EMSPAGES FAILED", 13, 10, 0

; 57h's region: EMS to EMS
mv		dd	40000
		db	1
mv_sh		dw	0
		dw	0
		dw	3
		db	1
mv_dh		dw	0
		dw	0
mv_dp		dw	0

frame		dw	0
free		dw	0
h1		dw	0
h2		dw	0
h_tmp		dw	0
func		db	0
