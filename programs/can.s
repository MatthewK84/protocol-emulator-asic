; CAN 2.0A at 500 kbit/s and 60 MHz: 120 clocks per bit. Lane 0 sends, lane 1 receives
; and acknowledges. Each lane needs a CAN transceiver between its pins and the bus.
;
; Lane 0: P0 = TXD, P1 = RXD. Host stream for one frame:
;   bits before the CRC (19 + 8 per data byte), then those bits from SOF, first bit on top
;   0x00 instead of a bit count stops the program
; The program adds the CRC, the stuff bits, and the end of the frame, and checks every
; recessive bit against the bus. Pushes 0 acknowledged, 1 nobody answered, or 2 lost
; arbitration. After a 2 it stops.
; Host CRC setup: width 15, poly 0x4599, init 0, xor 0.
.org 0
    set p0, 1
    oe p0, 1
    cfg 1, 1            ; JPIN looks at RXD
frame:
    pull
    mov x, osr
    mov acc, x
    jz txdone
    ldi wdh, 5          ; 11 quiet bits before a start
    ldi wdl, 0x60
quiet:
    wait fall p1
    jntmo quiet
    crcinit
    ldi wdl, 0          ; equal bits in a row
    ldi wdh, 1          ; the last bit sent
    pull
    ldi cnt, 8
bit:
    mov acc, osr
    shr acc, 7
    crcstep
    out p0, msb         ; clock 0 of the bit
    mov y, wdh
    mov wdh, acc
    xor acc
    jz same
    ldi wdl, 1
    jmp counted
same:
    add wdl, 1
    nop
counted:
    delay 80
    mov acc, wdh        ; sample at clock 90
    jz dominant
    jnpin lost          ; sent recessive, but the bus is dominant
    jmp mine
dominant:
    nop
    nop
mine:
    mov acc, wdl
    sub acc, 5
    jnz nostuff
    ldi y, 1            ; five equal bits: send the opposite one
    mov acc, wdh
    xor acc
    mov wdh, acc
    ldi wdl, 1
    delay 20
    jz stufflow
    set p0, 1
    jmp stuffed
stufflow:
    set p0, 0
    nop
stuffed:
    delay 92
nostuff:
    djnz x, more
    get osr, crc1       ; the data is out: 15 CRC bits next
    shl osr, 1
    get acc, crc0
    shr acc, 7
    mov y, acc
    or osr
    get isr, crc0
    shl isr, 1
    ldi x, 143          ; 128 marks the CRC bits
    ldi cnt, 8
    delay 11
    jmp bit
more:
    mov acc, x
    ldi y, 128
    xor acc
    jz trailer
    djnz cnt, keep
    ldi cnt, 8
    mov acc, x
    shr acc, 7
    jnz crcbyte
    pull
    delay 11
    jmp bit
crcbyte:
    mov osr, isr
    delay 11
    jmp bit
keep:
    delay 16
    jmp bit

lost:                   ; let the other sender finish, and stop
    ldi isr, 2
    push
    halt
trailer:
    delay 21
    set p0, 1           ; CRC delimiter
    ldi isr, 1
    delay 201           ; sample point of the ACK slot
    jpin txend
    ldi isr, 0
txend:
    push
    jmp frame
txdone:
    halt

; Lane 1: P0 = RXD, P1 = TXD. For each frame it pushes 3 header bytes (5 filler bits, then
; the 19 bits from SOF to the length), the data, 2 bytes of CRC and delimiter, and a
; verdict: 0 good and acknowledged, 1 bad CRC, 2 six equal bits in a row.
; Host CRC setup: the same, but with xor 0x4599.
.org 128
    set p1, 1
    oe p1, 1
    cfg 1, 0            ; JPIN looks at RXD
    cfg 2, 1
rxidle:
    ldi wdh, 5
    ldi wdl, 0x28
rxquiet:
    wait fall p0
    jntmo rxquiet
rxstart:
    wait fall p0
    jtmo rxstart
    ldi wdh, 0
    ldi wdl, 32
    ldi x, 0x83         ; 3 header bytes; 0x80 marks the header
    ldi cnt, 3
    ldi y, 1            ; the last bit
    ldi osr, 0          ; equal bits in a row
    delay 64
sample:                 ; the pin is read at clock 75 of the bit
    mov acc, osr
    sub acc, 5
    jz unstuff
    in p0, msb
    crcsteppin p0
    mov acc, isr
    shl acc, 7
    shr acc, 7
    xor acc
    jz equal
    ldi osr, 1
    mov acc, y
    ldi y, 1
    xor acc
    mov y, acc
    jmp stored
equal:
    add osr, 1
    delay 5
stored:
    djnz cnt, sameb
    push
    ldi cnt, 8
    sub x, 1
    mov acc, x
    jz verdict
    shl acc, 1
    jnz nextb
    mov acc, isr        ; the header is in: the length says how much follows
    shl acc, 4
    shr acc, 4
    add acc, 2
    mov x, acc
    jmp resync
sameb:
    delay 7
nextb:
    delay 6
resync:                 ; an edge restarts the bit; without one, keep counting
    wait edge p0
    jtmo noedge
    delay 69
    jmp sample
noedge:
    delay 54
    jmp sample

unstuff:                ; the bit after five equal ones must be the opposite
    mov acc, y
    jz wantone
    jpin broken
    jmp dropped
wantone:
    jnpin broken
    nop
dropped:
    ldi osr, 1
    ldi y, 1
    xor acc
    mov y, acc
    delay 18
    jmp resync

verdict:
    get acc, crc0
    get y, crc1
    or acc
    jnz wrongcrc
    delay 21
    set p1, 0           ; acknowledge for one bit
    delay 119
    set p1, 1
    ldi isr, 0
    jmp report
wrongcrc:
    ldi isr, 1
    jmp report
broken:
    ldi isr, 2
report:
    push
    jmp rxidle
