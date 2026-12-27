; Regression: after one expiry the counter stayed at 0 for the first cycle of the
; next stall, so every second timeout fired at once.
; P1 never moves. Expect equally spaced edges on P0.
    oe p0, 1
    ldi wdl, 100
    set p0, 1
    wait rise p1
    set p0, 0
    wait rise p1
    set p0, 1
    wait rise p1
    set p0, 0
    wait rise p1
    set p0, 1
    halt
