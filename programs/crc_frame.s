; Programmable CRC demo: CRC-16/IBM-style bit walk over a TX byte.
; Host writes CRC poly/init before START. Result is pushed to RX FIFO.
    ldi wdl, 32
    pull
    crcinit
    ldi cnt, 8
bitloop:
    mov acc, osr
    crcstep
    shr osr, 1
    djnz cnt, bitloop
    crcread
    mov isr, acc
    push
    get acc, crc1
    mov isr, acc
    push
    halt
