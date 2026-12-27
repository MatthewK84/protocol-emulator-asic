; 10BASE-T receive monitor: 6 clocks per bit, 10 Mbps at 60 MHz.
; Lane 0, P0 = data from a 10BASE-T receiver. Never wire this pin to an RJ45.
; Every frame is checked against its FCS as it arrives. RX FIFO, per frame:
;   0 good or 1 bad, then the length after the SFD, FCS included: low, high.
; P2 = last frame good, P3 = last frame bad.
; The frame bytes are not reported: one takes 48 clocks on the wire and more than
; five times that over the host SPI link. Lane 1 is free for another program.
; Host: WR_CRC with CRC-32 for a receiver (docs/framing-latency.md).

.org 0
    cfg 1, 0            ; JPIN looks at P0
    oe p2, 1
    oe p3, 1
listen:
    ldi x, 0
    ldi y, 0
    ldi wdh, 0
    ldi wdl, 0
quiet:
    wait edge p0
    jtmo quiet
    ldi wdl, 8          ; give up before the 250 ns end-of-frame level drops
    delay 2
; Preamble bits have one edge each, in the middle, so any edge finds the phase.
; Each wait opens 5 clocks after the last middle and skips the edge between bits.
seekzero:
    wait edge p0
    jtmo listen
    jnpin zero
    nop
    jmp seekzero
zero:
    crcinit
    nop
one:
    wait edge p0
    jtmo listen
    jnpin zero
    delay 2
    wait edge p0
    jtmo listen
    jpin locked         ; 0 then 11: end of the SFD
    nop
    jmp one
locked:
    delay 2
byte:
    wait edge p0        ; bit 0
    in p0, msb
    jtmo end
    mov acc, isr
    crcstep
    wait edge p0        ; bit 1
    crcsteppin p0
    add x, 1
    mov acc, x
    nop
    wait edge p0        ; bit 2
    crcsteppin p0
    jz carry
    delay 2
bit3:
    wait edge p0
    crcsteppin p0
    delay 3
    wait edge p0
    crcsteppin p0
    delay 3
    wait edge p0
    crcsteppin p0
    delay 3
    wait edge p0
    crcsteppin p0
    delay 3
    wait edge p0        ; bit 7
    crcsteppin p0
    delay 2
    jmp byte
carry:
    add y, 1
    jmp bit3
end:
    set p2, 0
    set p3, 0
    ldi wdl, 0
    mov osr, y
    get acc, crc0       ; XOR-out is the residue, so a good frame reads zero
    get y, crc1
    or acc
    get y, crc2
    or acc
    get y, crc3
    or acc
    ldi isr, 0
    jz good
    ldi isr, 1
    set p3, 1
    jmp report
good:
    set p2, 1
report:
    push
    mov isr, x
    push
    mov isr, osr
    push
    jmp listen
