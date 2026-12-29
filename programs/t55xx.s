; Writes T55xx RFID tags (T5557, ATA5577C). The chip makes the 125 kHz field itself.
; P0 = coil drive, a square wave. A gap is a pause in the wave.
; Host stream, one command after another:
;   n         field periods to wait first, in steps of 256 (2 ms). 0 stops the program
;   k         number of bits to send, then the bits, first bit on top. 0 sends none
; A tag needs 3 ms after power up and 6 ms after a write, so n is 2 or 3.
; One field period is 480 clocks. 0 is 24 periods, 1 is 56, a gap is 10, the first gap 15.
    set p0, 0
    oe p0, 1
    ldi wdh, 255
command:
    pull
    mov acc, osr
    jz done
    mov y, osr
wait:
    ldi cnt, 0          ; 256 periods
period:
    set p0, 1
    delay 239
    set p0, 0
    delay 238
    djnz cnt, period
    djnz y, wait
    pull
    mov acc, osr
    jz command
    mov x, osr
    pull
    ldi wdl, 8
    ldi y, 20           ; half periods in a write gap
    ldi acc, 30         ; start gap: 15 periods
startgap:
    delay 239
    djnz acc, startgap
bit:
    ldi cnt, 24
    mov acc, osr
    shr acc, 7
    jz field
    ldi cnt, 56
field:
    set p0, 1
    delay 239
    set p0, 0
    delay 238
    djnz cnt, field
    mov acc, y          ; write gap: 10 periods
gap:
    delay 239
    djnz acc, gap
    shl osr, 1
    djnz wdl, more
    pull
    ldi wdl, 8
more:
    djnz x, bit
    jmp command
done:
    halt
