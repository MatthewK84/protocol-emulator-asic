; Feasibility test: a 10BASE-T receiver that keeps every byte, 6 clocks per bit.
; It is not in programs/ because the 4-byte RX FIFO fills faster than the host can read
; it. The test in eth_rx_10m.rs empties the FIFO at once, as a packet buffer would.
;
; Lane 0, P0 = data from a 10BASE-T receiver. P2 = last frame good, P3 = last frame bad.
; RX FIFO, per frame: every byte after the SFD, FCS included, with its bits reversed
; (the first bit received is the top one), then 0 good or 1 bad, length low, length high.
; Host: WR_CRC with CRC-32 for a receiver (docs/framing-latency.md).
;
; The pin is read one clock after the edge that "wait edge" saw. One clock later has no
; margin left against the sender's clock. After each wait there is time for four
; instructions before the next one opens. X counts down from zero, so the length is
; 256 * Y - X.

.org 0
    cfg 1, 0            ; JPIN looks at P0
    cfg 2, 1            ; a full buffer drops a byte instead of stalling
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
    delay 1
    jmp byte
bits:
    wait edge p0        ; bit 2
    in p0, msb
    mov acc, isr
    crcstep
    nop
    wait edge p0        ; bit 3
    in p0, msb
    mov acc, isr
    crcstep
    nop
bit4:
    wait edge p0        ; bit 4
    in p0, msb
    mov acc, isr
    crcstep
    nop
    wait edge p0        ; bit 5
    in p0, msb
    mov acc, isr
    crcstep
    nop
    wait edge p0        ; bit 6
    in p0, msb
    mov acc, isr
    crcstep
    nop
    wait edge p0        ; bit 7
    in p0, msb
    mov acc, isr
    crcstep
    push                ; the whole byte, first bit on top
byte:
    wait edge p0        ; bit 0
    in p0, msb
    jtmo end            ; no edge: the frame is over
    mov acc, isr
    crcstep
    wait edge p0        ; bit 1
    in p0, msb
    mov acc, isr
    crcstep
    djnz x, bits        ; one more byte of this page
; One byte in 256 falls through and counts the page.
    wait edge p0        ; bit 2
    in p0, msb
    mov acc, isr
    crcstep
    add y, 1
    wait edge p0        ; bit 3
    in p0, msb
    mov acc, isr
    crcstep
    jmp bit4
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
    not x               ; -X, the low byte of the length
    add x, 1
    mov isr, x
    push
    mov isr, osr
    push
    jmp listen
