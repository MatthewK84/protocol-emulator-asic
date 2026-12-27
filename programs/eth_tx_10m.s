; Feasibility test: a 10BASE-T transmitter at 6 clocks per bit, 10 Mbps at 60 MHz.
; This is not in programs/ because nothing can feed it on the chip. A byte lasts 48
; clocks on the wire, and the host SPI link needs at least 192 to push one. The test in
; eth_tx_10m.rs keeps the TX FIFO full to find out whether the lane itself keeps up.
;
; Lane 0. P0 = data, P1 = driver enable, P2 = next bit, read back by the lane, P3 = underrun.
;   TX FIFO: n mod 256, ceil(n / 256), then n bytes from the destination address to
;   the end of the padding. The lane adds preamble, SFD, and FCS.
; Host: WR_CRC with CRC-32 (docs/framing-latency.md). Nothing else may use P2.
;
; The bit on the wire is held in the program counter: labels with "z" send a zero, "o"
; a one. Every bit has the same six clocks:
;   0 first half, the complement      3 second half, the data bit
;   1 put the next bit on P2          4 spare: fetch and count here
;   2 CRC step on this bit from P2    5 branch on the next bit
; P2 is read 4 to 7 clocks after it is written. The trip through the pad and the input
; synchronizer takes 3, so one more clock of delay is fine.

.org 0
    cfg 1, 2            ; JPIN looks at P2
    oe p0, 1
    oe p1, 1
    oe p2, 1
    oe p3, 1
idle:
    jtx frame
    jmp idle
frame:
    pull
    mov x, osr
    pull
    mov y, osr
    cfg 2, 1            ; from here an empty FIFO sets TMO instead of stalling
    ldi isr, 5
    ldi wdh, 4          ; FCS bytes
    crcinit
    set p0, 0           ; first half of preamble bit 0, which is a one
    set p1, 1
    delay 1
    ldi cnt, 31
preamble:
    set p0, 1           ; 1010...: one edge per bit, in the middle
    delay 5
    set p0, 0
    delay 4
    djnz cnt, preamble
    set p0, 1           ; the SFD ends in 11
    pull
    ldi cnt, 2
    set p0, 0
    out p2, lsb
    nop
    set p0, 1
    nop
zdata:
    jpin o0
z0:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    djnz cnt, zdata   ; bits 0 and 1
    jpin o2
z2:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    jtmo underrun      ; the FIFO was empty for this byte
    jpin o3
z3:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    djnz x, z3b      ; bytes left in this page
    jpin o4p
z4p:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    djnz y, z4b      ; pages left
    jpin o5l
z5l:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    mov acc, osr       ; data bit 7
    jpin o6l
z6l:
    set p0, 1
    crcsteppin p2
    crcstep            ; bit 7, early
    set p0, 0
    get osr, crc0
    jnz o7l
z7l:
    set p0, 1
    out p2, lsb
    get x, crc1
    set p0, 0
    get y, crc2
zfcs:
    jpin of
zf:
    set p0, 1
    out p2, lsb
    get acc, crc3
    set p0, 0
    djnz isr, zfcs   ; bits 0 to 4
    jpin of5
zf5:
    set p0, 1
    out p2, lsb
    ldi isr, 5
    set p0, 0
    nop
    jpin of6
zf6:
    set p0, 1
    out p2, lsb
    mov osr, x
    set p0, 0
    mov x, y
    jpin of7
zf7:
    set p0, 1
    out p2, lsb
    mov y, acc
    set p0, 0
    djnz wdh, zfcs
    jmp end
z3b:
    jpin o4
z4:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    nop
z4b:
    jpin o5
z5:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    ldi cnt, 2
    jpin o6
z6:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    pull
    jpin o7
z7:
    set p0, 1
    out p2, lsb
    crcsteppin p2
    set p0, 0
    jmp zdata
odata:
    jnpin z0
o0:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    djnz cnt, odata   ; bits 0 and 1
    jnpin z2
o2:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    jtmo underrun      ; the FIFO was empty for this byte
    jnpin z3
o3:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    djnz x, o3b      ; bytes left in this page
    jnpin z4p
o4p:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    djnz y, o4b      ; pages left
    jnpin z5l
o5l:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    mov acc, osr       ; data bit 7
    jnpin z6l
o6l:
    set p0, 0
    crcsteppin p2
    crcstep            ; bit 7, early
    set p0, 1
    get osr, crc0
    jz z7l
o7l:
    set p0, 0
    out p2, lsb
    get x, crc1
    set p0, 1
    get y, crc2
ofcs:
    jnpin zf
of:
    set p0, 0
    out p2, lsb
    get acc, crc3
    set p0, 1
    djnz isr, ofcs   ; bits 0 to 4
    jnpin zf5
of5:
    set p0, 0
    out p2, lsb
    ldi isr, 5
    set p0, 1
    nop
    jnpin zf6
of6:
    set p0, 0
    out p2, lsb
    mov osr, x
    set p0, 1
    mov x, y
    jnpin zf7
of7:
    set p0, 0
    out p2, lsb
    mov y, acc
    set p0, 1
    djnz wdh, ofcs
    jmp end
o3b:
    jnpin z4
o4:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    nop
o4b:
    jnpin z5
o5:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    ldi cnt, 2
    jnpin z6
o6:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    pull
    jnpin z7
o7:
    set p0, 0
    out p2, lsb
    crcsteppin p2
    set p0, 1
    jmp odata
end:
    set p0, 1           ; three bits high end the frame
    delay 17
    set p1, 0
    set p0, 0
    cfg 2, 0
    ldi isr, 3          ; 96-bit gap
gap:
    delay 200
    djnz isr, gap
    jmp idle
underrun:
    set p1, 0           ; drop the line without an FCS and stop
    set p0, 0
    set p3, 1
    halt
