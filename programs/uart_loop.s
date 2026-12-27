; UART loopback: uart_tx.s on lane 0 P0 and uart_rx.s on lane 1, moved to P0.
; Wire uio[0] to uio[4]. Idle high, 8N1, 16 cycles per bit.
.org 0
    ldi wdl, 64
    ldi wdh, 0
    oe p0, 1
    set p0, 1
    delay 16
    pull
    set p0, 0
    delay 15
    ldi cnt, 8
txbit:
    out p0, lsb
    delay 15
    djnz cnt, txbit
    set p0, 1
    delay 15
    halt

.org 128
    ldi wdl, 255
    ldi wdh, 16
    oe p0, 0
    wait fall p0
    ; 2-flop pin sync makes the observed fall late; delay 4 centers the first data bit.
    delay 4
    ldi cnt, 8
    ldi isr, 0
rxbit:
    delay 15
    in p0, lsb
    djnz cnt, rxbit
    delay 15
    push
    halt
