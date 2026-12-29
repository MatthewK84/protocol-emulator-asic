; ST7735 color display, 4-wire serial interface, 15 MHz clock at 60 MHz.
; P0 = CS_N, P1 = SCK, P2 = MOSI, P3 = D/C (0 = command, 1 = data).
; Host stream, one step after another:
;   n (1 to 127)    n command bytes follow
;   0x80 + n        n data bytes follow
;   0x00            stop
; CS_N goes high while the program waits for the next step, so the host sets the pauses
; the display needs, such as 120 ms after "sleep out".
    set p0, 1
    set p1, 0
    oe p0, 1
    oe p1, 1
    oe p2, 1
    oe p3, 1
step:
    pull
    jtmo step
    mov acc, osr
    jz done
    mov x, osr
    set p3, 0
    shr acc, 7
    jz go
    set p3, 1
go:
    ldi y, 0x7F
    and x
    set p0, 0
byte:
    pull
    ldi cnt, 8
bit:
    out p2, msb
    set p1, 1           ; the display samples here, 16.7 ns after the data
    set p1, 0
    djnz cnt, bit
    djnz x, byte
    set p0, 1
    jmp step
done:
    halt
