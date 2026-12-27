; IEEE 802.3 frames with 10BASE-T Manchester coding, 40 clocks per bit.
; That is 1.5 Mbps at 60 MHz, not 10 Mbps: the host SPI link cannot feed a frame
; faster. eth_10baset_rx.s checks received frames at the full 10 Mbps.
; Needs a line driver, receiver and magnetics. Never wire these pins to an RJ45.
;
; Lane 0 sends. P0 = data, P1 = driver enable, P2 = underrun (then halts).
;   TX FIFO: n mod 256, ceil(n / 256), then n bytes from the destination address
;   to the end of the padding. The lane adds preamble, SFD, and FCS, then the
;   end-of-frame high level and the interframe gap. Idle: a 6-clock link pulse
;   every 15 * 65536 clocks (100 ns every 16.4 ms at 60 MHz).
; Lane 1 receives on P0. RX FIFO: every byte after the SFD, FCS included, then
;   0 good, 1 bad FCS, 2 bad Manchester code or partial byte. P2 = good, P3 = bad.
; Host: WR_CRC with CRC-32 on both lanes (docs/framing-latency.md).

.org 0
    oe p0, 1
    oe p1, 1
    oe p2, 1
idle:
    ldi cnt, 15
next:
    ldi wdh, 0
    ldi wdl, 0
    pull
    jntmo frame
    djnz cnt, next
    set p1, 1           ; link pulse
    set p0, 1
    delay 5
    set p0, 0
    set p1, 0
    jmp idle
frame:
    mov x, osr
    pull
    mov y, osr
    crcinit
    set p0, 0           ; first half of preamble bit 0, which is a one
    set p1, 1
    delay 18
    ldi cnt, 31
preamble:
    set p0, 1           ; 1010...: one edge per bit, in the middle
    delay 39
    set p0, 0
    delay 38
    djnz cnt, preamble
    set p0, 1           ; the SFD ends in 11
    delay 19
    set p0, 0
    delay 19
    set p0, 1
    ldi wdl, 64         ; an empty FIFO in a frame is an underrun
    pull
    jtmo underrun
    mov isr, osr
    ldi cnt, 8
    delay 12
bit:
    mov osr, isr
    not osr
    out p0, lsb         ; first half: complement
    mov osr, isr
    mov acc, isr
    crcstep
    shr isr, 1
    delay 15
    out p0, lsb         ; second half: the data bit
    djnz cnt, hold
    djnz x, more
    djnz y, page
    get isr, crc0       ; FCS, low byte first
    get x, crc1
    get y, crc2
    get acc, crc3
    ldi wdh, 4
    ldi cnt, 8
    delay 8
fcsbit:
    mov osr, isr
    not osr
    out p0, lsb
    mov osr, isr
    shr isr, 1
    delay 17
    out p0, lsb
    djnz cnt, fcshold
    djnz wdh, fcsnext
    delay 17
    set p0, 1           ; three bits high end the frame
    delay 119
    set p1, 0
    set p0, 0
    ldi cnt, 15         ; 96-bit gap
gap:
    delay 255
    djnz cnt, gap
    jmp idle
fcsnext:
    mov isr, x
    mov x, y
    mov y, acc
    ldi cnt, 8
    delay 10
    jmp fcsbit
fcshold:
    delay 15
    jmp fcsbit
more:
    nop
page:
    pull
    jtmo underrun
    mov isr, osr
    ldi cnt, 8
    delay 9
    jmp bit
hold:
    delay 15
    jmp bit
underrun:
    set p1, 0           ; drop the line without an FCS and stop
    set p0, 0
    set p2, 1
    halt

.org 128
    cfg 1, 0            ; JPIN looks at P0
    oe p2, 1
    oe p3, 1
listen:
    ldi wdh, 0
    ldi wdl, 0
    sync rst
quiet:
    wait edge p0
    jtmo quiet
    ldi wdl, 60
    delay 28
; Preamble bits have one edge each, in the middle, so any edge finds the phase.
; A wait opens 30 clocks after the last middle and skips the edge between bits.
seekzero:
    wait edge p0
    jtmo listen
    jnpin zero
    delay 26
    jmp seekzero
zero:
    delay 26
    crcinit
one:
    wait edge p0
    jtmo listen
    jnpin zero
    delay 27
    wait edge p0
    jtmo listen
    jpin locked         ; 0 then 11: end of the SFD
    delay 26
    jmp one
locked:
    set p2, 0
    set p3, 0
    ldi cnt, 8
    delay 21
    jmp half
rxbit:
    wait edge p0
    jtmo end
    sync man p0         ; ACC = {violation, data}
    crcstep
    in p0, lsb
    shr acc, 1
    jnz code
    djnz cnt, part
    push
    ldi cnt, 8
    delay 17
    jmp half
part:
    delay 20
half:
    sync man p0         ; first half of the next bit
    jmp rxbit
end:
    mov acc, cnt
    sub acc, 8
    jnz code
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
    jmp bad
code:
    wait edge p0        ; skip what is left of the frame
    jntmo code
    ldi isr, 2
bad:
    set p3, 1
    jmp report
good:
    set p2, 1
report:
    ldi wdl, 0
    push
    jmp listen
