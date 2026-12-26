	.module start
	.globl _main
	.area VECTORS (ABS)
	.org 0xff80
start:
	sei
	cld
	ldx #0xff
	txs
	lda #0
	tax
1$:	sta 0x00,x
	sta 0x0200,x
	sta 0x0300,x
	sta 0x0400,x
	sta 0x0500,x
	sta 0x0600,x
	sta 0x0700,x
	inx
	bne 1$
	jmp _main
	.org 0xfffa
	.dw start, start, start
