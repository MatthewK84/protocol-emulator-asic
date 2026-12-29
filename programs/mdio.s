; MDIO controller (IEEE 802.3 clauses 22 and 45), MDC 2.5 MHz at 60 MHz.
; P0 = MDC, P1 = MDIO with a pull-up.
; Host stream: the frame itself, without the 32 ones in front.
;   write     4 bytes: start, operation, two addresses, turnaround 10, 16 data bits
;   read      2 bytes: the last two bits do not matter. Two bytes come back
; The second start bit and the operation bits tell a read from a write.
; The program stops when the TX side runs dry.
    set p0, 1
    oe p0, 1
frame:
    pull
    jtmo done
    mov x, osr
    set p1, 1
    oe p1, 1
    ldi cnt, 32
preamble:
    set p0, 0
    delay 11
    set p0, 1
    delay 10
    djnz cnt, preamble
    ldi cnt, 8
first:
    set p0, 0
    out p1, msb         ; the PHY samples on the rising edge
    delay 10
    set p0, 1
    delay 10
    djnz cnt, first
    pull
    mov acc, x
    ldi y, 0x20
    and acc             ; the upper operation bit is 1 for every read
    jnz read
    ldi x, 3
write:
    ldi cnt, 8
wbit:
    set p0, 0
    out p1, msb
    delay 10
    set p0, 1
    delay 10
    djnz cnt, wbit
    djnz x, wnext
    jmp frame
wnext:
    pull
    jmp write

read:
    ldi cnt, 6
abit:
    set p0, 0
    out p1, msb
    delay 10
    set p0, 1
    delay 10
    djnz cnt, abit
    set p0, 0           ; turnaround: the PHY takes the line
    oe p1, 0
    delay 10
    set p0, 1
    delay 11
    set p0, 0
    delay 11
    set p0, 1
    delay 9
    ldi x, 2
rbyte:
    ldi cnt, 8
rbit:
    set p0, 0
    delay 10
    in p1, msb          ; the level 350 ns after the last rising edge. The PHY may take 300
    set p0, 1
    delay 10
    djnz cnt, rbit
    push
    djnz x, rbyte
    jmp frame
done:
    oe p1, 0
    halt
