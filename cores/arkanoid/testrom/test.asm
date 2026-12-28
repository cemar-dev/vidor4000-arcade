; Schermata di prova per il core Arkanoid. Programma originale.
; Prova Z80, SDRAM, caratteri, sprite, colori, 68705, suono e comandi.

VIDEO:	equ 0E000h
SPR:	equ 0E800h
FRAME:	equ 0C000h
SECS:	equ 0C001h
PADDLE:	equ 0C002h
STARS:	equ 0C010h		; per ogni stella: x, y, dx, dy

	org 0
	di
	ld sp,0C7F0h
	im 1
	jp start

	ds 038h-$
	push af
	ld a,(FRAME)
	inc a
	ld (FRAME),a
	cp 59
	jr nz,irqend
	xor a
	ld (FRAME),a
	ld a,(SECS)
	add a,1
	daa
	ld (SECS),a
irqend:	pop af
	ei
	reti

start:	xor a
	ld (0D008h),a		; 68705 fermo
	ld hl,0C000h
	ld de,0C001h
	ld bc,007EFh
	ld (hl),a
	ldir
	ld hl,VIDEO
	ld de,VIDEO+1
	ld bc,00FFFh
	ld (hl),a
	ldir

	; schermata: indirizzo, colore, lunghezza, caratteri
	ld hl,screen
draw:	ld e,(hl)
	inc hl
	ld d,(hl)
	inc hl
	ld a,d
	or a
	jr z,drawn
	ld c,(hl)		; colore
	inc hl
	ld b,(hl)		; lunghezza
	inc hl
draw1:	ld a,c
	ld (de),a
	inc de
	ld a,(hl)
	ld (de),a
	inc hl
	push hl
	ld hl,-65		; una colonna a destra sulla TV
	add hl,de
	ex de,hl
	pop hl
	djnz draw1
	jr draw
drawn:
	ld hl,stars0
	ld de,STARS
	ld bc,16
	ldir

	; suono: canale A solo tono, muto
	ld bc,0073Eh
	call ym
	ld bc,00800h
	call ym

	ld a,080h
	ld (0D008h),a		; 68705 acceso
	ei

main:	halt
	call mcu
	call ship
	call stars
	call keys
	call clock
	jr main

; ------------------------------------------------------------
; B = registro, C = valore
ym:	ld a,b
	ld (0D000h),a
	ld a,c
	ld (0D001h),a
	ret

; chiede la posizione della manopola al 68705. Se non risponde entro un
; po' si va avanti con quella vecchia
mcu:	ld b,0
mcu1:	ld a,(0D00Ch)
	bit 6,a
	jr nz,mcu2		; ha letto il comando precedente
	djnz mcu1
	ret
mcu2:	ld a,055h
	ld (0D018h),a
	ld b,0
mcu3:	ld a,(0D00Ch)
	bit 7,a
	jr z,mcu4
	djnz mcu3
	ret
mcu4:	ld a,(0D018h)
	ld (PADDLE),a
	ld de,VIDEO+(29-20)*64+23*2+1
	call hex
	ret

; A in esadecimale da DE
hex:	push af
	rrca
	rrca
	rrca
	rrca
	call hex1
	pop af
hex1:	and 15
	add a,T_DIGIT
	ld (de),a
	ld hl,-64
	add hl,de
	ex de,hl
	ret

; l'astronave: due sprite affiancati nella direzione della manopola
ship:	ld a,(PADDLE)
	cp 184
	jr c,ship1
	ld a,184
ship1:	add a,16+12
	ld hl,SPR+0*4
	ld (hl),220
	inc hl
	ld (hl),a
	inc hl
	ld (hl),7*8
	inc hl
	ld (hl),SPR_SHIP
	inc hl
	ld (hl),220
	inc hl
	add a,16
	ld (hl),a
	inc hl
	ld (hl),7*8
	inc hl
	ld (hl),SPR_SHIP+1
	ret

; quattro stelle che rimbalzano
stars:	ld ix,STARS
	ld iy,SPR+4*4
	ld b,4
star1:	ld a,(ix+0)
	add a,(ix+2)
	ld (ix+0),a
	cp 18
	jr c,starx
	cp 199
	jr c,star2
starx:	ld a,(ix+2)
	neg
	ld (ix+2),a
star2:	ld a,(ix+1)
	add a,(ix+3)
	ld (ix+1),a
	cp 26
	jr c,stary
	cp 210
	jr c,star3
stary:	ld a,(ix+3)
	neg
	ld (ix+3),a
star3:	ld a,(ix+1)
	ld (iy+0),a
	ld a,(ix+0)
	add a,16
	ld (iy+1),a
	ld a,b			; colore
	add a,a
	add a,a
	add a,a
	ld (iy+2),a
	ld (iy+3),SPR_STAR
	ld de,4
	add ix,de
	add iy,de
	djnz star1
	ret

; quadratini dei tasti, e una nota per ognuno
keys:	ld a,(0D010h)
	cpl
	and 1
	ld e,a			; 0 fuoco
	ld a,(0D00Ch)
	ld c,a
	cpl
	and 7
	add a,a
	or e
	ld e,a			; 1 start 1, 2 start 2, 3 servizio
	ld a,c
	and 010h
	or e
	ld e,a			; 4 moneta
	push de
	ld hl,VIDEO+(29-4)*64+13*2
	ld b,5
key1:	ld a,2*8		; spento
	srl e
	jr nc,key2
	ld a,5*8		; acceso
key2:	ld (hl),a
	inc hl
	inc hl
	inc hl
	inc hl
	djnz key1
	pop de

	ld hl,notes
	ld b,5
key3:	srl e
	jr c,key4
	inc hl
	djnz key3
	ld bc,00800h		; nessun tasto: silenzio
	jp ym
key4:	ld c,(hl)
	ld b,0
	call ym
	ld bc,00100h
	call ym
	ld bc,0080Ch
	jp ym

clock:	ld a,(SECS)
	ld de,VIDEO+(29-17)*64+25*2+1
	jp hex

notes:	db 213,179,142,106,89	; periodi: 440, 524, 660, 884, 1053 Hz
stars0:	db 30,40,1,1, 80,70,-1,1, 120,150,2,1, 170,190,-1,-2

	include "screen.inc"
