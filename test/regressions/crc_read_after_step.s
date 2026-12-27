; Regression: CRCREAD right after CRCSTEP returned the value before the step.
; Default CRC-16 0x8005, init 0xFFFF, one data bit of 1: expect FE FF.
    crcinit
    ldi acc, 1
    crcstep
    crcread
    mov isr, acc
    get acc, crc1
    push
    mov isr, acc
    push
    halt
