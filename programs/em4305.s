; Writes EM4205 and EM4305 RFID tags. The chip makes the 125 kHz field itself.
; P0 = coil drive, a square wave. A field stop is a pause in the wave.
; Host stream, one command after another:
;   n         field periods to wait first, in steps of 256 (2 ms). 0 stops the program
;   k         number of bits to send, then the bits, first bit on top. 0 sends none
; A tag needs 11 ms after a write, so n is 6 there.
; One field period is 480 clocks. The first field stop is 55 periods.
; 1 is 32 periods of field. 0 is 18 periods of field and 23 without.
; A period is at most 2 clocks off, where the code moves to the next bit.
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
    ldi acc, 110        ; first field stop: 55 periods
firststop:
    delay 239
    djnz acc, firststop
bit:
    ldi cnt, 17
    mov acc, osr
    shr acc, 7
    jz field
    ldi cnt, 31
field:
    set p0, 1
    delay 239
    set p0, 0
    delay 238
    djnz cnt, field
    set p0, 1           ; the last period of the bit
    delay 239
    set p0, 0
    jnz next
    ldi acc, 46         ; field stop: 23 periods
stop:
    delay 239
    djnz acc, stop
next:
    delay 229
    shl osr, 1
    djnz wdl, more
    pull
    ldi wdl, 8
more:
    djnz x, bit
    jmp command
done:
    halt
