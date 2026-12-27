; Regression: FIFO strobes used to land one cycle late. The second PULL re-read
; the first byte and dropped the next one, and a PUSH into a FIFO that had just
; become full was lost without a timeout.
; Host pushes two bytes. Expect RX = second byte x4 and P0 high (5th PUSH stalled
; until the watchdog).
    oe p0, 1
    ldi wdl, 20
    pull
    pull
    mov isr, osr
    push
    push
    push
    push
    push
    jntmo done
    set p0, 1
done:
    halt
