; UART TX 8N1 on lane 0 pin P0. Bit period = 16 cycles.
; Host pushes one byte into the lane-0 TX FIFO before START.
    ldi wdl, 64
    ldi wdh, 0
    oe p0, 1
    set p0, 1
    delay 16
    pull
    set p0, 0
    delay 15
    ldi cnt, 8
bitloop:
    out p0, lsb
    delay 15
    djnz cnt, bitloop
    set p0, 1
    delay 15
    halt
