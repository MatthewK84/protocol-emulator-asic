; 1-Wire controller, standard speed at 60 MHz. P0 = DQ, open drain, 4.7k pull-up.
; Host stream, one step after another:
;   0x01      reset; pushes 0 if a device answered, 1 if not
;   0x40 + n  write the next n bytes (n up to 63)
;   0x80 + n  read n bytes, then push the CRC-8 over them; 0 means good
;   0x00      stop
; Host CRC setup: width 8, poly 0x8C, init 0, xor 0, reflected.
step:
    pull
    mov acc, osr
    jz done
    mov x, osr
    shr acc, 7
    jnz read
    mov acc, osr
    shr acc, 6
    jnz write
    ldi y, 0x72         ; reset: low for 490 us
    ldi x, 0xD8
    oe p0, 1
    delayxy
    oe p0, 0
    ldi y, 0x10         ; 70 us later the device holds the line low
    ldi x, 0x68
    delayxy
    ldi isr, 0
    in p0, msb
    ldi y, 0x60         ; 410 us to finish the slot
    ldi x, 0x18
    delayxy
    push
    jmp step

write:
    ldi y, 0x3F
    and x
    ldi y, 1
wbyte:
    pull
    ldi cnt, 8
wbit:
    oe p0, 1
    delay 256
    delay 104           ; 6 us low starts every slot
    mov acc, osr
    and acc
    jz wzero
    oe p0, 0            ; a 1 lets go here
wzero:
    ldi acc, 13
whold:
    delay 248
    djnz acc, whold     ; a 0 stays low for 60 us
    oe p0, 0
    delay 256
    delay 256
    delay 90            ; 10 us recovery
    shr osr, 1
    djnz cnt, wbit
    djnz x, wbyte
    jmp step

read:
    ldi y, 0x7F
    and x
    crcinit
rbyte:
    ldi cnt, 8
rbit:
    oe p0, 1
    delay 180           ; 3 us low
    oe p0, 0
    delay 256
    delay 256           ; sample 11.6 us after the slot starts
    in p0, lsb
    crcsteppin p0
    ldi acc, 14
rhold:
    delay 249
    djnz acc, rhold
    djnz cnt, rbit
    push
    djnz x, rbyte
    crcread
    mov isr, acc
    push
    jmp step
done:
    halt
