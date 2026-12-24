; UART RX 8N1 on lane 0 pin P1. Idle high. Bit period = 16 cycles.
    ldi wdl, 255
    ldi wdh, 16
    oe p1, 0
    wait fall p1
    ; 2-flop pin sync makes the observed fall late; delay 4 centers the first data bit.
    delay 4
    ldi cnt, 8
    ldi isr, 0
bitloop:
    delay 15
    in p1, lsb
    djnz cnt, bitloop
    delay 15
    push
    halt
