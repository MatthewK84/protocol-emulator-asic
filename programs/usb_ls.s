; USB low-speed packets at 40 clocks per bit: 1.5 Mbps at 60 MHz.
; P0 = D+, P1 = D-. Lane 0 sends packets, lane 1 receives them. Lane 0 P2 is low
; while a packet is on the wire, for a transceiver's active-low output enable.
; Idle (J) is D- high. See programs/README.md for the wiring a real bus needs.
;
; Lane 0 adds SYNC, NRZI, bit stuffing, the CRC, and the end of packet. Host sends
;   TX FIFO: n, c, then n/8-1 bytes starting with the PID
;     n = 16 + payload bits (0 sends a bare keep-alive end of packet)
;     c = 4 * CRC bits + 2  (tokens 22, data 66, handshakes 2)
; Lane 1 pushes every byte from the PID on, CRC included, then a status byte:
;   0 good, 1 bad CRC, 2 bit-stuff error. P2 = good, P3 = bad.
; Host: WR_CRC with CRC-5 for tokens or CRC-16 for data (docs/framing-latency.md).

.org 0
    set p1, 1
    oe p0, 1
    oe p1, 1
    set p2, 1
    oe p2, 1
packet:
    ldi wdh, 0
    ldi wdl, 0          ; wait up to 65536 clocks for the next packet
    pull
    jtmo done
    mov x, osr
    pull
    mov y, osr
    set p2, 0
    mov acc, x
    jz eop              ; keep-alive
    ldi isr, 0x80       ; SYNC
    ldi cnt, 8
    ldi wdh, 0xAA       ; line level: bit 0 = D+, bit 1 = D-
bit:
    mov acc, isr
    crcstep
    shl acc, 7
    jz zero
    add wdl, 1          ; count ones for stuffing
    jmp drive
zero:
    not wdh
    ldi wdl, 0
drive:
    mov osr, wdh
    out p0, lsb         ; bit edge, D- follows one clock later
    out p1, lsb
    mov acc, wdl
    sub acc, 6
    jnz nostuff
    delay 32
    not wdh             ; sixth one: insert a zero
    ldi wdl, 0
    mov osr, wdh
    out p0, lsb
    out p1, lsb
    delay 3
nostuff:
    shr isr, 1
    djnz x, more
    mov x, y            ; payload done: send the CRC
    shr x, 2
    mov acc, x
    jz short
    mov acc, y
    shl acc, 6
    jz covered
    crcinit             ; empty data packet: drop the SYNC and PID bits
    jmp loadcrc
covered:
    nop
    nop
loadcrc:
    get isr, crc0
    ldi cnt, 8
    delay 15
crcbit:
    mov acc, isr
    shr isr, 1
    shl acc, 7
    jz crczero
    add wdl, 1
    jmp crcdrive
crczero:
    not wdh
    ldi wdl, 0
crcdrive:
    mov osr, wdh
    out p0, lsb         ; bit edge
    out p1, lsb
    mov acc, wdl
    sub acc, 6
    jnz crcnostuff
    delay 32
    not wdh
    ldi wdl, 0
    mov osr, wdh
    out p0, lsb
    out p1, lsb
    delay 3
crcnostuff:
    djnz x, crcmore
    delay 5
short:
    delay 29
eop:
    set p0, 0           ; two bits of SE0, then J
    set p1, 0
    delay 78
    set p1, 1
    delay 40
    set p2, 1
    jmp packet
crcmore:
    djnz cnt, crchold
    get isr, crc1
    delay 24
    jmp crcbit
crchold:
    delay 25
    jmp crcbit
more:
    djnz cnt, hold
    ldi cnt, 8
    mov acc, y          ; low bits of Y are 2 after SYNC and 1 after the PID
    shl acc, 6
    jz payload
    crcinit             ; the CRC covers what follows the PID
    sub y, 1
    jmp fetch
payload:
    delay 3
fetch:
    pull
    mov isr, osr
    delay 15
    jmp bit
hold:
    delay 24
    jmp bit
done:
    oe p0, 0
    oe p1, 0
    halt

.org 128
    oe p2, 1
    oe p3, 1
listen:
    ldi wdh, 0
    ldi wdl, 0
    ldi cnt, 8
    ldi osr, 2          ; 2 = in SYNC, 1 = in PID, 0 = PID done, 128 = payload seen
    sync rst
    wait rise p0        ; first K of SYNC
    jtmo stop
    set p2, 0
    set p3, 0
    ldi wdl, 11         ; edge window: 6 clocks either side
    delay 3
sample:
    ldi isr, 0
    in p0, msb
    in p1, msb
    mov acc, isr
    jz end              ; both low: SE0
    sync nrzi p0
    mov y, acc
    sync stuff p0
    jz keep
    sub acc, 2
    jnz stufferr
    delay 14            ; stuffed zero: drop it
    jmp align
keep:
    mov acc, y
    crcstep
    shl y, 7
    shr x, 1
    or x
    djnz cnt, partial
    ldi cnt, 8
    mov acc, osr
    shl acc, 1
    jz body
    crcinit
    sub osr, 1
    sub acc, 4
    jz skipsync
    mov isr, x
    push                ; PID
    jmp align
body:
    ldi osr, 128
    mov isr, x
    push
    delay 3
    jmp align
skipsync:
    nop
    nop
    jmp align
partial:
    delay 11
align:
    wait edge p0        ; every transition restarts the bit clock
    jtmo sample         ; no transition: a one, so coast
    delay 5
    jmp sample
end:
    ldi isr, 0
    mov acc, osr
    jz good             ; no payload, so no CRC to check
    get acc, crc0       ; XOR-out is set so a good packet reads zero
    get y, crc1
    or acc
    jz good
    ldi isr, 1
    jmp bad
stufferr:
    ldi isr, 2
bad:
    set p3, 1
    jmp report
good:
    set p2, 1
report:
    push
    ldi wdl, 0
se0:
    ldi isr, 0          ; skip to the end of the packet
    in p0, msb
    in p1, msb
    mov acc, isr
    jnz se0
    wait pin p1 1
    jmp listen
stop:
    halt
