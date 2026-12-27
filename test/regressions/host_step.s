; Regression: HOST_STEP opened the lane for one cycle, but the fetch-valid flag
; needed that same cycle, so no instruction ever executed.
; With HOST_RUN low, each step pulse must run exactly one clock.
    oe p0, 1
    set p0, 1
    set p0, 0
    delay 2
    set p0, 1
    halt
