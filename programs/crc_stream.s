; Streaming CRC, any width 1..32. No packet buffer on either side.
;
; Lane 0 sends payload then CRC on P0, one bit every 20 clocks, with P1 high for
; the whole frame. The CRC follows the last payload bit with no gap.
; Lane 1 steps its CRC from the pin and gives a verdict when P1 falls:
; P2 high = good, P3 high = bad. RX FIFO gets {bad, stamp low, stamp high}.
;
; Host: WR_CRC both lanes (see docs/framing-latency.md), then TX_PUSH lane 0 with
; payload bit count, CRC width, and the payload bytes, first bit in bit 0.

    oe p0, 1
    oe p1, 1
    ldi wdl, 0          ; 0 = 65536 clocks: wait for a slow host
    pull
    mov x, osr          ; payload bits
    pull
    mov y, osr          ; CRC bits
    crcinit
    ldi cnt, 8
    pull
    set p1, 1
bit:
    mov acc, osr
    out p0, lsb         ; bit edge
    crcstep
    djnz x, more
    get osr, crc0       ; payload done: queue all four CRC bytes
    mov x, y
    get y, crc1
    get isr, crc2
    get acc, crc3
    ldi cnt, 8
    delay 11
crcbit:
    out p0, lsb         ; bit edge
    djnz x, crcmore
    delay 18
    set p1, 0           ; exactly one bit after the last edge
    set p0, 0
    halt
crcmore:
    djnz cnt, crchold
    ldi cnt, 8
    mov osr, y
    mov y, isr
    mov isr, acc
    delay 12
    jmp crcbit
crchold:
    delay 16
    jmp crcbit
more:
    djnz cnt, hold
    ldi cnt, 8
    pull
    delay 12
    jmp bit
hold:
    delay 14
    jmp bit

.org 128
    cfg 1, 1            ; JPIN looks at P1
    oe p2, 1
    oe p3, 1
    ldi wdl, 0
    crcinit
    wait rise p1
    jtmo stop
    delay 10            ; middle of the first bit
rbit:
    crcsteppin p0
    delay 17
    jnpin check         ; frame ended before this bit
    jmp rbit
check:
    tscap
    get acc, crc0       ; XOR-out is set so a good frame reads zero
    get y, crc1
    or acc
    get y, crc2
    or acc
    get y, crc3
    or acc
    jz good
    set p3, 1
    ldi isr, 1
    jmp report
good:
    set p2, 1
    ldi isr, 0
    nop
report:
    push
    get isr, tsl
    push
    get isr, tsh
    push
stop:
    halt
